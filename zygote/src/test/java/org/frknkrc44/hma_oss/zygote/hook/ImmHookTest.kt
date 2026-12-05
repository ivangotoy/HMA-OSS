package org.frknkrc44.hma_oss.zygote.hook

import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * The hook takes the first listed name the input method service declares. From Android 16 it
 * declares both, and only the public method still runs with the app's calling identity.
 */
class ImmHookTest {
    @Test
    fun publicSubtypeListMethodIsHookedFirst() {
        assertEquals("getEnabledInputMethodSubtypeList", ENABLED_SUBTYPE_LIST_METHODS.first())
    }
}
