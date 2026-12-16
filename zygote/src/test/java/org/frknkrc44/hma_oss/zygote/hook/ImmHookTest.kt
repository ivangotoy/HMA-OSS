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

    private data class Ime(val pkg: String, val service: String)

    private fun pick(methods: List<Ime>?, pkg: String, cls: String) =
        pickInputMethod(methods, pkg, cls, { it.pkg }, { it.service })

    @Test
    fun spoofedServiceIsPickedWhenThePackageHasSeveral() {
        val methods = listOf(Ime("com.example.ime", "com.example.ime.Voice"), Ime("com.example.ime", "com.example.ime.Keys"))
        assertEquals(methods[1], pick(methods, "com.example.ime", "com.example.ime.Keys"))
    }

    @Test
    fun firstServiceOfThePackageWhenTheClassIsNotListed() {
        val methods = listOf(Ime("com.other", "com.other.Ime"), Ime("com.example.ime", "com.example.ime.Voice"))
        assertEquals(methods[1], pick(methods, "com.example.ime", "com.example.ime.Gone"))
    }

    @Test
    fun noServiceOfThePackageGivesNull() {
        assertEquals(null, pick(listOf(Ime("com.other", "com.other.Ime")), "com.example.ime", "com.example.ime.Keys"))
        assertEquals(null, pick(null, "com.example.ime", "com.example.ime.Keys"))
    }
}
