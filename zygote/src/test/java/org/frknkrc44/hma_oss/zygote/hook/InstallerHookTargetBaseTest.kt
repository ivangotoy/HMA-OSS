package org.frknkrc44.hma_oss.zygote.hook

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class InstallerHookTargetBaseTest {
    /**
     * The faked installer is the Play Store: faking it for the Play Store itself would make the
     * package manager take it for the installer of every app (silent uninstall, installer of record).
     */
    @Test
    fun installerIsNotFakedForThePlayStore() {
        assertFalse(installerMayBeFakedFor("com.android.vending"))
    }

    @Test
    fun installerIsFakedForOtherCallers() {
        assertTrue(installerMayBeFakedFor("made.up.caller"))
    }
}
