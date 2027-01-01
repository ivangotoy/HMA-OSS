package org.frknkrc44.hma_oss.zygote.hook

import android.os.Binder
import android.os.IBinder
import android.os.IInterface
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
}
