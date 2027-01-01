package org.frknkrc44.hma_oss.zygote.hook

import org.junit.Assert.assertEquals
import org.junit.Test

/** The method of a settings call is taken from its place, whatever the app writes before it. */
class ContentProviderHookTest {
    private fun methodOf(vararg args: Any?) = args[callMethodIndex(args.size)]

    @Test
    fun methodIsFoundOnEveryVersion() {
        assertEquals("GET_secure", methodOf("transport", "made.up.app", "settings", "GET_secure", "name", null)) // 10
        assertEquals("GET_secure", methodOf("transport", "made.up.app", null, "settings", "GET_secure", "name", null)) // 11
        assertEquals("GET_secure", methodOf("transport", "attribution source", "settings", "GET_secure", "name", null)) // 12
    }

    @Test
    fun attributionTagIsNotTakenForTheMethod() {
        assertEquals("GET_secure", methodOf("transport", "made.up.app", "GET_global", "settings", "GET_secure", "name", null))
    }
}
