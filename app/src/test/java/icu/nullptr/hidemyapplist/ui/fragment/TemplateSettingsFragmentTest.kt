package icu.nullptr.hidemyapplist.ui.fragment

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** OK in the template name dialog saves a delete or an empty name, never over a taken name. */
class TemplateSettingsFragmentTest {
    @Test
    fun takenNameIsNotSaved() {
        assertFalse(savesOnConfirm(delete = false, name = "example"))
    }

    @Test
    fun emptyNameIsSaved() {
        assertTrue(savesOnConfirm(delete = false, name = null))
    }

    @Test
    fun deleteIsSaved() {
        assertTrue(savesOnConfirm(delete = true, name = "example"))
    }
}
