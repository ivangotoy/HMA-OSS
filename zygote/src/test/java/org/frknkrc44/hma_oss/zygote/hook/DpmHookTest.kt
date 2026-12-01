package org.frknkrc44.hma_oss.zygote.hook

import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Test

/**
 * L3: DevicePolicyManagerService.getActiveAdmins answers null when no admin is active, so the
 * hooked reply with every admin hidden must be null too, not an empty list a caller can tell apart.
 */
class DpmHookTest {
    @Test
    fun everyAdminHiddenReadsAsNoAdmin() {
        assertNull(activeAdminsReply(emptyList<String>()))
    }

    @Test
    fun visibleAdminsAreReturnedAsFiltered() {
        val visible = listOf("made.up.admin/.Receiver")
        assertSame(visible, activeAdminsReply(visible))
    }
}
