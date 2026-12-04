package org.frknkrc44.hma_oss.zygote.hook

import org.junit.Assert.assertEquals
import org.junit.Test

class ContentProviderHookTest {
    private val spoofedNames = linkedSetOf("made_up_first", "made_up_second", "made_up_third")

    /**
     * A table's real ids keep growing (each write takes the next one), so the made-up ids must not
     * follow the highest returned id: they stay apart from every id a real setting reaches.
     */
    @Test
    fun syntheticIdsStayAboveRealIds() {
        val ids = spoofedNames.map { syntheticSettingId(spoofedNames, it) }

        assertEquals(listOf(2_000_001L, 2_000_002L, 2_000_003L), ids)
    }

    @Test
    fun syntheticIdCellIsTextLikeTheProviderRows() {
        val cell = syntheticSettingIdCell(2_000_001L)

        assertEquals(String::class, cell::class)
        assertEquals("2000001", cell)
    }

    @Test
    fun syntheticRowIsNotPreservedInRestoreLikeTheProviderRows() {
        assertEquals("false", syntheticSettingCell("is_preserved_in_restore"))
    }
}
