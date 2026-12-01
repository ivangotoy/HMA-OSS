package org.frknkrc44.hma_oss.zygote.hook

import icu.nullptr.hidemyapplist.common.Constants
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class InstallerHookTargetBaseTest {
    /**
     * The user-app answer names the Play Store as installer: faking it for the Play Store itself
     * would make the package manager take it for the installer of every user app (silent
     * uninstall, installer of record).
     */
    @Test
    fun userAppInstallerIsNotFakedForThePlayStore() {
        assertFalse(installerMayBeFakedFor("com.android.vending", Constants.FAKE_INSTALLATION_SOURCE_USER))
    }

    /** The system-app answer names no installer, so the Play Store keeps it as configured. */
    @Test
    fun systemAppInstallerStaysFakedForThePlayStore() {
        assertTrue(installerMayBeFakedFor("com.android.vending", Constants.FAKE_INSTALLATION_SOURCE_SYSTEM))
    }

    @Test
    fun userAppInstallerIsFakedForOtherCallers() {
        assertTrue(installerMayBeFakedFor("made.up.caller", Constants.FAKE_INSTALLATION_SOURCE_USER))
    }
}
