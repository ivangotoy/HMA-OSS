package org.frknkrc44.hma_oss.zygote.hook

import android.content.ComponentName
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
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
}
