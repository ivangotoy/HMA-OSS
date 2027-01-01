package org.frknkrc44.hma_oss.zygote.hook

import android.content.ComponentName
import android.content.IntentFilter
import org.junit.Assert.assertEquals
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

/** Android's answer to getPreferredActivities only loses entries: nothing is put into it. */
class PmsHookTarget29N30Test {
    private val isHidden = { name: String -> name == "made.up.hidden" }

    @Test
    fun hiddenAppsLeaveBothLists() {
        val kept = List(2) { IntentFilter() }
        val filters = mutableListOf(IntentFilter(), kept[0], IntentFilter(), kept[1])
        val activities = listOf("made.up.hidden", "made.up.one", "made.up.hidden", "made.up.two")
            .map { ComponentName(it, ".Main") }.toMutableList()

        assertEquals(2, removeHiddenActivities(filters, activities, isHidden))

        assertEquals(listOf("made.up.one", "made.up.two"), activities.map { it.packageName })
        assertEquals(2, filters.size)
        kept.forEachIndexed { index, filter -> assertSame(filter, filters[index]) }
    }

    @Test
    fun emptyAnswerStaysEmpty() {
        val filters = mutableListOf<IntentFilter>()
        val activities = mutableListOf<ComponentName>()

        assertEquals(0, removeHiddenActivities(filters, activities, isHidden))
        assertTrue(filters.isEmpty() && activities.isEmpty())
        assertEquals(0, removeHiddenActivities(null, null, isHidden))
    }
}
