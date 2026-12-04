package org.frknkrc44.hma_oss.zygote.hook

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class BroadcastHookTest {
    private fun notHooked(vararg names: String) = names.filterNot { it in LEGACY_QUEUE_ENTRY_METHODS }

    @Test
    fun enqueuedRecordsAreFiltered() {
        assertEquals(
            emptyList<String>(),
            notHooked("enqueueParallelBroadcastLocked", "enqueueOrderedBroadcastLocked"),
        )
    }

    /** A record sent with FLAG_RECEIVER_REPLACE_PENDING enters the legacy queue through these instead. */
    @Test
    fun replacingRecordsAreFiltered() {
        assertEquals(
            emptyList<String>(),
            notHooked("replaceParallelBroadcastLocked", "replaceOrderedBroadcastLocked"),
        )
    }

    private val hiddenPairs = setOf("made.up.sender" to "made.up.hidden")

    private fun skipReason(caller: String?, targetApp: String?) =
        hiddenReceiverSkipReason(caller, targetApp) { from, to -> (from to to) in hiddenPairs }

    /** The per-process queues skip a receiver of a broadcast to an app hidden from its sender. */
    @Test
    fun receiverOfAHiddenTargetIsSkipped() {
        assertEquals(HIDDEN_RECEIVER_SKIP_REASON, skipReason("made.up.sender", "made.up.hidden"))
    }

    @Test
    fun receiverOfAVisibleTargetIsLeftToThePolicy() {
        assertNull(skipReason("made.up.sender", "made.up.visible"))
    }

    @Test
    fun broadcastWithoutSenderOrTargetIsLeftToThePolicy() {
        assertNull(skipReason(null, "made.up.hidden"))
        assertNull(skipReason("made.up.sender", null))
    }

    private class Record

    @Suppress("unused", "UNUSED_PARAMETER")
    private class SkipPolicy {
        private fun shouldSkipMessage(r: Record, target: String): String? = null
        private fun shouldSkipMessage(r: Record, target: Int): String? = null
        fun shouldSkipMessage(r: Record, target: Any): String? = null
        fun shouldSkipMessage(r: Record, target: Any, preflight: Boolean): String? = null
    }

    /** The hooked overload is the public one with an Object target, among private ones with as many parameters. */
    @Test
    fun publicObjectOverloadIsHooked() {
        val methods = SkipPolicy::class.java.declaredMethods
        // the declared order is not specified: both orders put a private overload first once
        for (order in listOf(methods, methods.reversedArray())) {
            val method = publicSkipMessageMethod(order, Record::class.java)
            assertEquals(listOf(Record::class.java, Any::class.java), method?.parameterTypes?.toList())
        }
    }

    @Test
    fun missingOverloadIsNotHooked() {
        assertNull(publicSkipMessageMethod(Record::class.java.declaredMethods, Record::class.java))
    }
}
