package org.frknkrc44.hma_oss.zygote.hook

import org.junit.Assert.assertEquals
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
}
