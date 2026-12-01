package org.frknkrc44.hma_oss.zygote.hook

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The execute fallback lets the starter answer a hidden start as a missing activity (wait result,
 * RESULT_CANCELED) by pointing the intent at a class that cannot exist, while the starter still has
 * to resolve it; an already resolved request keeps the plain not-found answer.
 */
class ActivityHookTest {
    @Test
    fun unresolvedHiddenStartIsRedirected() {
        assertTrue(redirectsHiddenStart("made.up.target", activityResolved = false))
    }

    @Test
    fun resolvedStartIsNotRedirected() {
        assertFalse(redirectsHiddenStart("made.up.target", activityResolved = true))
    }

    @Test
    fun startWithoutTargetIsNotRedirected() {
        assertFalse(redirectsHiddenStart(null, activityResolved = false))
    }
}
