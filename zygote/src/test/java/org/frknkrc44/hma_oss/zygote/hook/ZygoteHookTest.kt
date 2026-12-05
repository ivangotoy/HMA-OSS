package org.frknkrc44.hma_oss.zygote.hook

import android.content.pm.ServiceInfo
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotSame
import org.junit.Test

/**
 * The service record hook runs an isolated service in the app zygote. The ServiceInfo it is given
 * can be the package's own (Android 10, user 0), which every later lookup of the service returns.
 */
class ZygoteHookTest {
    @Test
    fun appZygoteFlagIsSetOnACopy() {
        val resolved = ServiceInfo().apply { flags = ServiceInfo.FLAG_ISOLATED_PROCESS }

        val started = appZygoteServiceInfo(resolved)

        assertNotSame(resolved, started)
        assertEquals(ServiceInfo.FLAG_ISOLATED_PROCESS, resolved.flags)
        assertEquals(ServiceInfo.FLAG_ISOLATED_PROCESS or ServiceInfo.FLAG_USE_APP_ZYGOTE, started.flags)
    }
}
