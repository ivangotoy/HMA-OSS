package org.frknkrc44.hma_oss.ui.fragment

import icu.nullptr.hidemyapplist.common.JsonConfig
import icu.nullptr.hidemyapplist.common.settings_presets.ReplacementItem
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.io.OutputStream

/** Export reports a failed write; restore keeps the parts it does not overwrite. */
class BackupRestoreFragmentTest {
    private fun settings(value: String) =
        JsonConfig.SettingsTemplate(mutableSetOf(ReplacementItem("example_setting", value, "global")))

    @Test
    fun exportWritesTheConfigText() {
        val out = ByteArrayOutputStream()
        assertTrue(writeExport({ out }, "{}"))
        assertEquals("{}", out.toString())
    }

    @Test
    fun exportWithoutAStreamFails() {
        assertFalse(writeExport({ null }, "{}"))
    }

    @Test
    fun exportFailsWhenTheProviderFailsToWrite() {
        val broken = object : OutputStream() {
            override fun write(b: Int) = throw IOException("provider failed")
        }
        assertFalse(writeExport({ broken }, "{}"))
    }

    @Test
    fun keptSettingsTemplatesSurviveWhenOnlyThoseAreNotOverwritten() {
        val imported = JsonConfig()
        imported.settingsTemplates["both"] = settings("imported")
        val current = JsonConfig()
        current.settingsTemplates["both"] = settings("current")
        current.settingsTemplates["current only"] = settings("current")
        current.templates["current template"] = JsonConfig.Template(false, setOf("com.example.app"))
        current.scope["com.example.app"] = JsonConfig.AppConfig()

        keepNotOverwritten(imported, overwriteApps = true, overwriteTemplates = true, overwriteSettingsTemplates = false) { current }

        assertEquals(setOf("both", "current only"), imported.settingsTemplates.keys)
        assertEquals(settings("imported"), imported.settingsTemplates["both"])
        assertTrue(imported.templates.isEmpty())
        assertTrue(imported.scope.isEmpty())
    }

    @Test
    fun currentConfigIsNotReadWhenEverythingIsOverwritten() {
        keepNotOverwritten(JsonConfig(), overwriteApps = true, overwriteTemplates = true, overwriteSettingsTemplates = true) {
            throw AssertionError("current config read")
        }
    }
}
