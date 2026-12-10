package org.frknkrc44.hma_oss.ui.activity

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** Saved screen state is dropped on the first create in a process and restored after that. */
class MainActivityTest {
    @Test
    fun firstCreateInANewProcessStartsWithoutTheSavedState() {
        assertNull(ProcessStart().stateToRestore("saved"))
    }

    @Test
    fun laterCreateInTheSameProcessRestoresTheSavedState() {
        val start = ProcessStart()
        start.stateToRestore(null)
        assertEquals("saved", start.stateToRestore("saved"))
    }
}
