package org.frknkrc44.hma_oss.zygote.hook

import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Test

class DpmHookTest {
    /**
     * DevicePolicyManagerService.getActiveAdmins answers null when no admin is active, so the hooked
     * reply with every admin hidden must be null too, not an empty list a caller can tell apart.
     */
    @Test
    fun everyAdminHiddenReadsAsNoAdmin() {
        assertNull(activeAdminsReply(emptyList<String>()))
    }

    @Test
    fun visibleAdminsAreReturnedAsFiltered() {
        val visible = listOf("made.up.admin/.Receiver")
        assertSame(visible, activeAdminsReply(visible))
    }

    /** An owner hidden from the caller reads as the service's "no owner" reply (null). */
    @Test
    fun hiddenOwnerReadsAsNoOwner() {
        assertNull(ownerReply("made.up.owner", { it }) { it == "made.up.owner" })
    }

    @Test
    fun visibleOwnerIsReturnedAsItIs() {
        val owner = "made.up.owner"
        assertSame(owner, ownerReply(owner, { it }) { false })
    }

    @Test
    fun ownerWithoutPackageIsReturnedAsItIs() {
        val owner = "made.up.owner"
        assertSame(owner, ownerReply(owner, { null }) { true })
    }
}
