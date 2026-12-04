package org.frknkrc44.hma_oss.zygote.hook

import android.content.SyncAdapterType
import org.frknkrc44.hma_oss.zygote.util.Logcat.logD
import org.frknkrc44.hma_oss.zygote.util.ServiceUtils.getPackagesForUidLocal
import org.frknkrc44.hma_oss.zygote.util.ZLUtils.callMethod
import org.frknkrc44.hma_oss.zygote.util.ZygoteConstants.CONTENT_SERVICE_CLASS

class SyncManagerHook : IFrameworkHook {
    override val TAG = "SyncManagerHook"

    override fun load() {
        hooker.apply {
            // the binder methods, not SyncManager.getSyncAdapterTypes: ContentService calls that one
            // with the calling identity cleared, where the caller can no longer be told apart. When
            // getSyncAdapterTypes reaches getSyncAdapterTypesAsUser through the hook, the outer pass
            // gets the filtered array and removes nothing more.
            for (name in arrayOf("getSyncAdapterTypes", "getSyncAdapterTypesAsUser")) hookAfter(
                CONTENT_SERVICE_CLASS,
                name,
            ) { methodName, _, hookData ->
                val caller = getPackagesForUidLocal(pms).firstOrNull {
                    service.isHookEnabled(it)
                } ?: return@hookAfter

                @Suppress("UNCHECKED_CAST")
                val result = hookData.result as? Array<SyncAdapterType> ?: return@hookAfter

                val filtered = result.filterNot {
                    val packageName = callMethod(it, "getPackageName") as? String
                    service.shouldHide(caller, packageName)
                }

                val filterCount = result.size - filtered.size
                if (filterCount > 0) {
                    hookData.result = filtered.toTypedArray()
                    logD(TAG) { "@$methodName: $filterCount entries hidden from $caller" }
                    service.increasePMFilterCount(caller, filterCount)
                }
            }
        }
    }
}
