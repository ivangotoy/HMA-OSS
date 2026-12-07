package org.frknkrc44.hma_oss.ui.adapter

import icu.nullptr.hidemyapplist.service.ConfigManager.PTType
import icu.nullptr.hidemyapplist.service.ConfigManager.PresetInfo
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Test

/**
 * A header row and a preset row never share a recycled view: bind gives a header the header look
 * and keeps the click listener the view already had, and a preset row does not undo that look.
 */
class AppPresetListAdapterTest {
    // the constructor reads the presets and notifies observers, which the android.jar stubs cannot
    // do: an instance without it, holding the list the constructor would build
    private fun adapterWith(rows: List<PresetInfo>): AppPresetListAdapter {
        val unsafeClass = Class.forName("sun.misc.Unsafe")
        val unsafe = unsafeClass.getDeclaredField("theUnsafe").apply { isAccessible = true }.get(null)
        val adapter = unsafeClass.getMethod("allocateInstance", Class::class.java)
            .invoke(unsafe, AppPresetListAdapter::class.java) as AppPresetListAdapter
        AppPresetListAdapter::class.java.getDeclaredField("list").apply { isAccessible = true }
            .set(adapter, rows.toMutableList())
        return adapter
    }

    @Test
    fun headerRowsAndPresetRowsHaveDifferentViewTypes() {
        val adapter = adapterWith(listOf(
            PresetInfo("ignored_apps", PTType.IGNORED_APPS, "Ignored apps"),
            PresetInfo("preset", null, "App presets"),
            PresetInfo("made_up_apps", PTType.APP, "Made-up apps"),
            PresetInfo("settings_preset", null, "Settings presets"),
            PresetInfo("made_up_settings", PTType.SETTINGS, "Made-up settings"),
        ))

        val header = adapter.getItemViewType(1)
        assertEquals(header, adapter.getItemViewType(3))
        for (row in listOf(0, 2, 4)) {
            assertNotEquals("row $row shares the header view type", header, adapter.getItemViewType(row))
        }
    }
}
