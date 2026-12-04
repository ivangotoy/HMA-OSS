package org.frknkrc44.hma_oss.zygote.hook

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * Which usage events a caller is sent and the string pool sent with them: a kept event must not
 * name a hidden app, and every string a kept event references must be in the pool, since up to
 * Android 14 UsageEvents.writeToParcel throws for a string missing from it.
 */
class UsageStatsHookTest {
    private data class Event(
        val packageName: String?,
        val className: String?,
        val taskRootPackage: String? = null,
        val taskRootClass: String? = null,
    )

    private val hidden = "made.up.hidden"
    private val visible = "made.up.visible"

    private fun kept(events: List<Event>, includeTaskRoots: Boolean) = keptUsageEvents(
        events,
        { it.packageName },
        if (includeTaskRoots) Event::taskRootPackage else null,
    ) { it == hidden }

    private fun pool(kept: List<Event>) = usageEventsStringPool(kept) {
        listOf(it.packageName, it.className, it.taskRootPackage, it.taskRootClass)
    }

    @Test
    fun eventOfAHiddenAppIsDropped() {
        val events = listOf(Event(hidden, "$hidden.Main"), Event(visible, "$visible.Main"))
        assertEquals(listOf(events[1]), kept(events, includeTaskRoots = false))
    }

    @Test
    fun eventInATaskRootedAtAHiddenAppIsDroppedWhenTaskRootsAreSent() {
        val events = listOf(Event(visible, "$visible.Main", hidden, "$hidden.Main"))
        assertEquals(emptyList<Event>(), kept(events, includeTaskRoots = true))
    }

    @Test
    fun taskRootsAreNotJudgedWhenTheyAreNotSent() {
        val events = listOf(Event(visible, "$visible.Main", hidden, "$hidden.Main"))
        assertEquals(events, kept(events, includeTaskRoots = false))
    }

    /**
     * A hidden app's event in a task rooted at a visible app names the visible app too: it stays in
     * the pool, as do the task root strings of the kept events.
     */
    @Test
    fun poolHoldsEveryStringOfTheKeptEventsAndNoOther() {
        val launcher = "made.up.launcher"
        val events = listOf(
            Event(hidden, "$hidden.Main", visible, "$visible.Main"),
            Event(visible, "$visible.Main", launcher, "$launcher.Home"),
        )
        assertArrayEquals(
            arrayOf(launcher, "$launcher.Home", visible, "$visible.Main"),
            pool(kept(events, includeTaskRoots = true)),
        )
    }
}
