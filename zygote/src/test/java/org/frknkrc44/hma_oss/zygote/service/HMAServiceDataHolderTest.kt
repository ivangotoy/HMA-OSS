package org.frknkrc44.hma_oss.zygote.service

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.concurrent.ConcurrentHashMap

/** What system_server keeps of the names and uids apps ask for has a limit, and is right after an install. */
class HMAServiceDataHolderTest {
    private val holder = HMAServiceDataHolder()

    private fun cachedUids() = HMAServiceDataHolder::class.java.getDeclaredField("uidPackagesCache")
        .apply { isAccessible = true }.get(holder) as ConcurrentHashMap<*, *>

    @Test
    fun madeUpNamesAreKeptUpToTheLimit() {
        repeat(20_000) { holder.putShouldHideUidCache(10_100, "made.up.caller", "made.up.name$it") }

        val kept = (0 ..< 20_000).count { holder.shouldHideFromUid(10_100, "made.up.name$it") == true }
        assertEquals(HMAServiceDataHolder.MAX_CACHED_QUERIES, kept)
        assertEquals("made.up.caller", holder.findCallerByUid(10_100))
    }

    @Test
    fun nameLongerThanAPackageNameIsNotKept() {
        val longest = "a".repeat(HMAServiceDataHolder.MAX_PACKAGE_NAME)
        holder.putShouldHideUidCache(10_100, "made.up.caller", longest)
        holder.putShouldHideUidCache(10_100, "made.up.caller", longest + "a")

        assertEquals(true, holder.shouldHideFromUid(10_100, longest))
        assertEquals(false, holder.shouldHideFromUid(10_100, longest + "a"))
    }

    @Test
    fun madeUpUidsAreKeptUpToTheLimitAndStillAnswered() {
        for (uid in 0 ..< 20_000) {
            assertArrayEquals(arrayOf("made.up.app$uid"), holder.getOrPutUidPackageCache(uid) { arrayOf("made.up.app$uid") })
            assertTrue(cachedUids().size <= HMAServiceDataHolder.MAX_CACHED_UIDS)
        }
    }

    @Test
    fun packageAddedToASharedUidIsSeen() {
        holder.getOrPutUidPackageCache(10_100) { arrayOf("made.up.first") }
        holder.clearUidPackageCache()

        val both = arrayOf("made.up.first", "made.up.second")
        assertArrayEquals(both, holder.getOrPutUidPackageCache(10_100) { both })
    }
}
