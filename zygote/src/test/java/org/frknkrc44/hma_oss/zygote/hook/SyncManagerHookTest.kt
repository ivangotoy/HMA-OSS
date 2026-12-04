package org.frknkrc44.hma_oss.zygote.hook

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * The sync adapter types are filtered at the ContentService binder methods. SyncManager is called by
 * them with the calling identity cleared, where the app that asked can no longer be told apart.
 */
class SyncManagerHookTest {
    @Test
    fun filteredInContentService() {
        assertEquals("com.android.server.content.ContentService", SYNC_ADAPTER_TYPES_CLASS)
    }

    @Test
    fun bothBinderMethodsAreFiltered() {
        assertArrayEquals(
            arrayOf("getSyncAdapterTypes", "getSyncAdapterTypesAsUser"),
            SYNC_ADAPTER_TYPES_METHODS,
        )
    }
}
