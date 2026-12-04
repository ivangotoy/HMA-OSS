package org.frknkrc44.hma_oss.zygote.hook

import android.accessibilityservice.AccessibilityServiceInfo
import android.content.pm.ParceledListSlice
import android.os.Binder
import android.os.Build
import android.os.IInterface
import icu.nullptr.hidemyapplist.common.Utils.getPackageName
import icu.nullptr.hidemyapplist.common.settings_presets.AccessibilityPreset
import org.frknkrc44.hma_oss.zygote.util.Logcat.logD
import org.frknkrc44.hma_oss.zygote.util.ServiceUtils
import org.frknkrc44.hma_oss.zygote.util.ZLUtils.getArgument
import org.frknkrc44.hma_oss.zygote.util.ZLUtils.returnType
import org.frknkrc44.hma_oss.zygote.util.ZygoteConstants.ACCESSIBILITY_SERVICE_CLASS

class AccessibilityHook : IFrameworkHook {
    override val TAG = "AccessibilityHook"

    override fun load() {
        hooker.apply {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) {
                hookAfter(
                    ACCESSIBILITY_SERVICE_CLASS,
                    "getInstalledAccessibilityServiceList",
                ) { methodName, _, hookData ->
                    val callingApps = ServiceUtils.getPackagesForUidLocal(pms)
                    if (callingApps.isEmpty()) return@hookAfter

                    @Suppress("UNCHECKED_CAST")
                    val returnedList = hookData.result as? List<AccessibilityServiceInfo> ?: return@hookAfter

                    val caller = callingApps.firstOrNull { callerIsSpoofed(it) } ?: return@hookAfter

                    val newList = returnedList.filterNot { accInfo ->
                        service.shouldHide(caller, accInfo.resolveInfo.getPackageName())
                    }

                    val count = returnedList.size - newList.size
                    if (count > 0) {
                        logD(TAG) { "@$methodName returning filtered list for ${callingApps.contentToString()}" }
                        hookData.result = newList
                    }
                }
            }

            hookBefore(
                ACCESSIBILITY_SERVICE_CLASS,
                "getEnabledAccessibilityServiceList",
            ) { methodName, frame, hookData ->
                val callingApps = ServiceUtils.getPackagesForUidLocal(pms)
                if (callingApps.isEmpty()) return@hookBefore

                val caller = callingApps.firstOrNull { callerIsSpoofed(it) }
                if (caller != null) {
                    logD(TAG) { "@$methodName returning empty list for ${callingApps.contentToString()}" }

                    val returnedList = java.util.ArrayList<AccessibilityServiceInfo>()
                    hookData.result = if ("Parcel" in frame.returnType.simpleName) {
                        ParceledListSlice(returnedList)
                    } else {
                        returnedList
                    }
                }
            }

            hookBefore(
                ACCESSIBILITY_SERVICE_CLASS,
                "addClient",
            ) { _, frame, hookData ->
                // a client living in system_server is its own AccessibilityManager, which may connect
                // while it serves an app: answering 0 there would leave it unregistered for good
                if (isLocalClient(frame.getArgument(1))) return@hookBefore

                val callingApps = ServiceUtils.getPackagesForUidLocal(pms)
                if (callingApps.isEmpty()) return@hookBefore

                val caller = callingApps.firstOrNull { callerIsSpoofed(it) }
                if (caller != null) {
                    hookData.result = 0L
                }
            }
        }
    }

    private fun callerIsSpoofed(caller: String) =
        getEnabledSettingsPresets(caller).contains(AccessibilityPreset.NAME)
}

/** A client that is a local binder lives in system_server: it is system_server's own manager. */
internal fun isLocalClient(client: Any?) = (client as? IInterface)?.asBinder() is Binder
