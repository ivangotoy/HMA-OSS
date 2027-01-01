package org.frknkrc44.hma_oss.zygote.hook

import android.content.ComponentName
import android.content.IntentFilter
import org.frknkrc44.hma_oss.zygote.util.Logcat.logD
import org.frknkrc44.hma_oss.zygote.util.Logcat.logI
import org.frknkrc44.hma_oss.zygote.util.ZLUtils.getArgument
import org.frknkrc44.hma_oss.zygote.util.ZygoteConstants.PACKAGE_MANAGER_SERVICE_CLASS

abstract class PmsHookTarget29N30 : PmsHookTargetBase() {

    override fun load() {
        hooker.apply {
            hookAfter(
                PACKAGE_MANAGER_SERVICE_CLASS,
                "getPackageInfoInternal",
            ) { methodName, frame, hookData ->
                applyPackageHiding(
                    methodName,
                    hookData,
                    { frame.getArgument(4) as? Int },
                    { frame.getArgument(1) as? String },
                    ::getPackagesForUidLocal,
                    null,
                )
            }

            hookAfter(
                PACKAGE_MANAGER_SERVICE_CLASS,
                "getApplicationInfoInternal",
            ) { methodName, frame, hookData ->
                applyPackageHiding(
                    methodName,
                    hookData,
                    { frame.getArgument(3) as? Int },
                    { frame.getArgument(1) as? String },
                    ::getPackagesForUidLocal,
                    null,
                )
            }

            // Android fills the two lists itself, so what it keeps from a caller (an instant app gets
            // nothing) stays kept; the hidden apps are taken out of what it gives
            @Suppress("UNCHECKED_CAST")
            hookAfter(
                PACKAGE_MANAGER_SERVICE_CLASS,
                "getPreferredActivities",
            ) { methodName, frame, hookData ->
                val caller = getPackagesForUidLocal().firstOrNull {
                    service.isHookEnabled(it)
                } ?: return@hookAfter

                val filteredEntryCount = removeHiddenActivities(
                    frame.getArgument(1) as? MutableList<IntentFilter>,
                    frame.getArgument(2) as? MutableList<ComponentName>,
                ) { service.shouldHide(caller, it) }

                if (filteredEntryCount > 0) {
                    logD(TAG) { "@$methodName caller: $caller, hidden: $filteredEntryCount" }
                    hookData.result = 0 // AOSP returns 0 on Android 10 and 11
                    val last = lastFilteredApp.getAndSet(caller)
                    if (last != caller) logI(TAG) { "@$methodName: query from $caller" }
                    service.increasePMFilterCount(caller, filteredEntryCount)
                }
            }
        }
    }
}

/** Takes the entries of hidden apps out of both lists of getPreferredActivities, which go in step. */
internal fun removeHiddenActivities(
    filters: MutableList<IntentFilter>?,
    activities: MutableList<ComponentName>?,
    isHidden: (String) -> Boolean,
): Int {
    if (activities == null) return 0

    var removed = 0
    for (index in activities.indices.reversed()) {
        if (!isHidden(activities[index].packageName)) continue

        activities.removeAt(index)
        if (filters != null && index < filters.size) filters.removeAt(index)
        removed++
    }

    return removed
}
