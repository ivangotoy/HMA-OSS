package org.frknkrc44.hma_oss.zygote.hook

import android.content.ComponentName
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

    /** The platform writes input method ids in short form: a service class inside its package is written from the dot. */
    @Test
    fun enabledInputMethodsValueIsTheShortInputMethodId() {
        assertEquals(
            "made.up.keyboard/.KeyboardService",
            enabledInputMethodsValue(ComponentName("made.up.keyboard", "made.up.keyboard.KeyboardService")),
        )
    }

    @Test
    fun serviceClassOutsideItsPackageKeepsTheFullName() {
        assertEquals(
            "made.up.keyboard/other.made.up.KeyboardService",
            enabledInputMethodsValue(ComponentName("made.up.keyboard", "other.made.up.KeyboardService")),
        )
    }
}
