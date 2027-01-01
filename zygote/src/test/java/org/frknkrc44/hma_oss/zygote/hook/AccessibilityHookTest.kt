package org.frknkrc44.hma_oss.zygote.hook

import android.os.Binder
import android.os.IBinder
import android.os.IInterface
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.lang.reflect.Proxy

/**
 * addClient is answered only for apps: their clients reach system_server as remote binders, while
 * system_server's own AccessibilityManager registers a local one and must not be left unregistered.
 */
class AccessibilityHookTest {
    private fun clientOf(binder: IBinder) = object : IInterface {
        override fun asBinder() = binder
    }

    @Test
    fun localClientIsSystemServersOwn() {
        assertTrue(isLocalClient(clientOf(object : Binder() {})))
    }

    @Test
    fun remoteClientIsAnApp() {
        val remote = Proxy.newProxyInstance(javaClass.classLoader, arrayOf(IBinder::class.java)) { _, _, _ -> null } as IBinder
        assertFalse(isLocalClient(clientOf(remote)))
    }

    @Test
    fun noClientIsNotLocal() {
        assertFalse(isLocalClient(null))
    }

    /** A remote binder that keeps its death recipients as the system does: one more for each link. */
    private class Remote {
        val links = mutableListOf<IBinder.DeathRecipient>()
        val binder = Proxy.newProxyInstance(Remote::class.java.classLoader, arrayOf(IBinder::class.java)) { self, method, args ->
            when (method.name) {
                "linkToDeath" -> { links += args[0] as IBinder.DeathRecipient; null }
                "unlinkToDeath" -> links.remove(args[0])
                "hashCode" -> System.identityHashCode(self)
                "equals" -> self === args[0]
                else -> null
            }
        } as IBinder
    }

    @Test
    fun clientAddedManyTimesIsLinkedOnce() {
        val remote = Remote()
        val clients = ClientSet()

        repeat(1000) { clients.add(remote.binder) }
        assertEquals(1, remote.links.size)

        repeat(1000) {
            assertTrue(clients.remove(remote.binder))
            clients.add(remote.binder)
        }
        assertEquals(1, remote.links.size)

        assertTrue(clients.remove(remote.binder))
        assertEquals(0, remote.links.size)
        assertFalse(clients.remove(remote.binder))
    }

    @Test
    fun deadClientIsForgotten() {
        val remote = Remote()
        val clients = ClientSet()

        clients.add(remote.binder)
        remote.links.single().binderDied()

        assertFalse(clients.remove(remote.binder))
    }
}
