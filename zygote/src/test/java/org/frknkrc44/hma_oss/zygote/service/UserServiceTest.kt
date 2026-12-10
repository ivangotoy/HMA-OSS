package org.frknkrc44.hma_oss.zygote.service

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.fail
import org.junit.Test

/**
 * The provider taken to hand the binder to the manager is released after the call, whether the call
 * returns or throws: each reference left behind keeps the manager's process at foreground priority.
 */
class UserServiceTest {
    private val provider = Any()

    @Test
    fun providerIsReleasedAfterTheCall() {
        var released = 0
        val reply = callThenRelease(provider, { released++ }) { "reply" }

        assertEquals("reply", reply)
        assertEquals(1, released)
    }

    @Test
    fun providerIsReleasedWhenTheCallThrows() {
        var released = 0
        try {
            callThenRelease(provider, { released++ }) { throw SecurityException("made-up") }
            fail("the call's exception was swallowed")
        } catch (_: SecurityException) {
        }

        assertEquals(1, released)
    }

    @Test
    fun noProviderIsNeitherCalledNorReleased() {
        var released = 0
        val reply = callThenRelease(null as Any?, { released++ }) { "reply" }

        assertNull(reply)
        assertEquals(0, released)
    }
}
