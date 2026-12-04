package org.frknkrc44.hma_oss.zygote.hook

import android.content.ComponentName
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Test

/**
 * Owners are hidden in the replies of the DevicePolicyManagerService binder methods, judged by the
 * app the reply names. The Owners getters stay unhooked: the service also reads them for its own
 * checks.
 */
class DpmHookTest {
    @Test
    fun ownersAreHiddenAtTheBinderReplies() {
        assertArrayEquals(
            arrayOf(
                "getDeviceOwnerComponent",
                "getDeviceOwnerComponentOnUser",
                "getProfileOwnerAsUser",
                "getProfileOwner",
                "getProfileOwnerOrDeviceOwnerSupervisionComponent",
            ),
            OWNER_REPLY_METHODS,
        )
    }

    @Test
    fun ownerReplyIsJudgedByTheAppItNames() {
        assertEquals("made.up.owner", ownerReplyPackage(ComponentName("made.up.owner", "made.up.owner.Admin")))
    }

    /** The service answers null for no owner: there is nothing to hide and the reply stays as it is. */
    @Test
    fun noOwnerNamesNoApp() {
        assertNull(ownerReplyPackage(null))
    }

    private val owner = ComponentName("made.up.owner", "made.up.owner.Admin")

    private fun ownerReply(reply: ComponentName?, isHidden: (String) -> Boolean) =
        replyOrHidden(reply, ownerReplyPackage(reply), null, isHidden)

    /** An owner hidden from the caller reads as the service's "no owner" reply (null). */
    @Test
    fun hiddenOwnerReadsAsNoOwner() {
        assertNull(ownerReply(owner) { it == "made.up.owner" })
    }

    @Test
    fun visibleOwnerIsReturnedAsItIs() {
        assertSame(owner, ownerReply(owner) { false })
    }

    @Test
    fun noOwnerIsNotJudged() {
        assertNull(ownerReply(null) { throw AssertionError("judged a reply that names no app") })
    }

    /** isAdminActive answers false for an admin hidden from the caller. */
    @Test
    fun hiddenAdminReadsAsInactive() {
        assertEquals(false, replyOrHidden(true, "made.up.admin", false) { true })
    }
}
