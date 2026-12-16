package org.frknkrc44.hma_oss.zygote.hook

import android.accessibilityservice.AccessibilityServiceInfo
import android.content.pm.ParceledListSlice
import android.os.Binder
import android.os.Build
import android.os.IBinder
import android.os.IInterface
import icu.nullptr.hidemyapplist.common.Utils.getCallingUser
import icu.nullptr.hidemyapplist.common.Utils.getPackageName
import icu.nullptr.hidemyapplist.common.settings_presets.AccessibilityPreset
import org.frknkrc44.hma_oss.zygote.util.Logcat.logD
import org.frknkrc44.hma_oss.zygote.util.ZLUtils.dumpArgs
import org.frknkrc44.hma_oss.zygote.util.ZLUtils.getArgument
import org.frknkrc44.hma_oss.zygote.util.ZLUtils.returnType
import org.frknkrc44.hma_oss.zygote.util.ZygoteConstants.ACCESSIBILITY_SERVICE_CLASS

class AccessibilityHook : IFrameworkHook {
    override val TAG = "AccessibilityHook"

    val clientUids = ClientBinders()

    override fun load() {
        hooker.apply {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) {
                hookAfter(
                    ACCESSIBILITY_SERVICE_CLASS,
                    "getInstalledAccessibilityServiceList",
                ) { methodName, _, hookData ->
                    val callingApps = getPackagesForUidLocal()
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

            hookAfter(
                ACCESSIBILITY_SERVICE_CLASS,
                "getEnabledAccessibilityServiceList",
            ) { methodName, frame, hookData ->
                val callingApps = getPackagesForUidLocal()
                if (callingApps.isEmpty()) return@hookAfter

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

            @Suppress("FoldInitializerAndIfToElvis")
            hookBefore(
                ACCESSIBILITY_SERVICE_CLASS,
                "addClient",
            ) { _, frame, hookData ->
                // a client living in system_server is its own AccessibilityManager, which may connect
                // while it serves an app: answering 0 there would leave it unregistered for good
                if (isLocalClient(frame.getArgument(1))) return@hookBefore

                val args = frame.dumpArgs()
                val callback = args[1]
                if (callback == null) return@hookBefore

                val userId = args[2] as Int
                if (userId !in arrayOf(getCallingUser(), -3)) return@hookBefore

                val caller = getPackagesForUidLocal().firstOrNull { callerIsSpoofed(it) }
                if (caller != null) {
                    (callback as? IInterface)?.asBinder()?.let { clientUids.add(it) }
                    hookData.result = 0L
                }
            }

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                @Suppress("FoldInitializerAndIfToElvis")
                hookAfter(
                    ACCESSIBILITY_SERVICE_CLASS,
                    "removeClient",
                    handleAfterThrows = true,
                ) { _, frame, hookData ->
                    val args = frame.dumpArgs()
                    val callback = args[1]
                    if (callback == null) return@hookAfter

                    val userId = args[2] as Int
                    if (userId !in arrayOf(getCallingUser(), -3)) return@hookAfter

                    val caller = getPackagesForUidLocal().firstOrNull { callerIsSpoofed(it) }
                    val remove = (callback as? IInterface)?.asBinder()?.let {
                        clientUids.remove(it)
                    } ?: false
                    if (caller != null && remove) {
                        hookData.throwable = null
                        hookData.result = true
                    }
                }
            }
        }
    }

    private fun callerIsSpoofed(caller: String) =
        getEnabledSettingsPresets(caller).contains(AccessibilityPreset.NAME)
}

/** A client that is a local binder lives in system_server: it is system_server's own manager. */
internal fun isLocalClient(client: Any?) = (client as? IInterface)?.asBinder() is Binder

/**
 * The binders of the clients whose addClient was answered for a spoofed app. addClient and removeClient
 * run on binder threads, and an app that dies never calls removeClient: each binder leaves the set on
 * its own death, so the set does not grow for the life of system_server.
 */
class ClientBinders {
    private val recipients = HashMap<IBinder, IBinder.DeathRecipient>()

    fun add(binder: IBinder) {
        val recipient = IBinder.DeathRecipient { remove(binder) }
        synchronized(recipients) {
            if (binder in recipients) return
            // a binder that is already dead throws here and is not kept: its death is never reported
            if (runCatching { binder.linkToDeath(recipient, 0) }.isFailure) return
            recipients[binder] = recipient
        }
    }

    fun remove(binder: IBinder): Boolean {
        val recipient = synchronized(recipients) { recipients.remove(binder) } ?: return false
        // after a death the link is gone already and unlinkToDeath throws
        runCatching { binder.unlinkToDeath(recipient, 0) }
        return true
    }

    operator fun contains(binder: IBinder) = synchronized(recipients) { binder in recipients }
}
