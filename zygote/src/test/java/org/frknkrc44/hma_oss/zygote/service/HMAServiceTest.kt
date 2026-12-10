package org.frknkrc44.hma_oss.zygote.service

import android.os.FileObserver
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import java.io.File

/** Package-added and config paths of HMAService that the fork changed. */
class HMAServiceTest {
    /** A package installed only in another user is still resolved, past a user whose lookup fails. */
    @Test
    fun packageOfAnotherUserIsResolved() {
        val asked = mutableListOf<Int>()
        val found = firstInAnyUser(listOf(0, 10, 11)) { id ->
            asked += id
            when (id) {
                0 -> null
                10 -> throw SecurityException("made-up")
                else -> "made.up.app in user $id"
            }
        }

        assertEquals("made.up.app in user 11", found)
        assertEquals(listOf(0, 10, 11), asked)
    }

    @Test
    fun packageOfNoUserIsNotResolved() {
        assertNull(firstInAnyUser(listOf(0, 10)) { null as String? })
    }

    /** A GMS-connected app found on a package event goes into the saved cache, once. */
    @Test
    fun gmsResultIsSavedOnceWhenItIsNew() {
        val cache = mutableSetOf<String>()
        var saved = 0

        addThenSave(cache, "made.up.gms", qualifies = true) { saved++ }
        addThenSave(cache, "made.up.gms", qualifies = true) { saved++ }
        addThenSave(cache, "made.up.plain", qualifies = false) { saved++ }

        assertEquals(setOf("made.up.gms"), cache)
        assertEquals(1, saved)
    }

    /** The config is replaced by a rename: the observer stops on the old file, then starts again. */
    @Test
    fun configObserverStartsAgainAfterItStops() {
        val calls = mutableListOf<String>()
        val observer = object : FileObserver(File("made-up-config.json"), CLOSE_WRITE) {
            override fun onEvent(event: Int, path: String?) {}
            override fun startWatching() { calls += "start" }
            override fun stopWatching() { calls += "stop" }
        }

        observer.restartWatching()

        assertEquals(listOf("stop", "start"), calls)
    }
}
