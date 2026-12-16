package org.frknkrc44.hma_oss.zygote.hook

import android.os.Binder
import android.os.IBinder
import android.os.IInterface
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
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

    /** A remote binder that keeps the death recipients linked to it, as a client binder of an app. */
    private class AppBinder {
        val linked = mutableListOf<IBinder.DeathRecipient>()
        val binder = Proxy.newProxyInstance(javaClass.classLoader, arrayOf(IBinder::class.java)) { proxy, method, args ->
            when (method.name) {
                "linkToDeath" -> { linked += args[0] as IBinder.DeathRecipient; null }
                "unlinkToDeath" -> linked.remove(args[0])
                "hashCode" -> System.identityHashCode(proxy)
                "equals" -> proxy === args[0]
                else -> null
            }
        } as IBinder
    }

    @Test
    fun aClientThatDiesWithoutRemoveClientLeavesTheSet() {
        val app = AppBinder()
        val clients = AccessibilityHook().clientUids
        clients.add(app.binder)
        assertTrue(app.binder in clients)
        val recipient = app.linked.singleOrNull()
        assertNotNull("no death recipient linked to the client binder", recipient)
        recipient!!.binderDied()
        assertFalse(app.binder in clients)
    }

    @Test
    fun removeClientUnlinksTheDeathRecipient() {
        val app = AppBinder()
        val clients = AccessibilityHook().clientUids
        clients.add(app.binder)
        assertTrue(clients.remove(app.binder))
        assertEquals(0, app.linked.size)
        assertFalse(clients.remove(app.binder))
    }
}
