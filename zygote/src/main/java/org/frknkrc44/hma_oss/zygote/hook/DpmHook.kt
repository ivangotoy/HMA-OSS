package org.frknkrc44.hma_oss.zygote.hook

import android.content.ComponentName
import android.os.Binder
import com.v7878.unsafe.invoke.EmulatedStackFrame
import icu.nullptr.hidemyapplist.common.Constants
import org.frknkrc44.hma_oss.zygote.service.HookData
import org.frknkrc44.hma_oss.zygote.util.Logcat.logD
import org.frknkrc44.hma_oss.zygote.util.Logcat.logI
import org.frknkrc44.hma_oss.zygote.util.ServiceUtils.getPackagesForUidLocal
import org.frknkrc44.hma_oss.zygote.util.ZLUtils.getArgument
import org.frknkrc44.hma_oss.zygote.util.ZygoteConstants.DEVICE_POLICY_MANAGER_CLASS
import java.util.concurrent.atomic.AtomicReference

class DpmHook : IFrameworkHook {
    override val TAG = "DpmHook"

    private val lastDPMApp: AtomicReference<String?> = AtomicReference(null)

    @Suppress("UNCHECKED_CAST")
    override fun load() {
        hooker.apply {
            hookAfter(
                DEVICE_POLICY_MANAGER_CLASS,
                "isAdminActive",
            ) { methodName, frame, hookData ->
                val result = frame.getArgument(1) as? ComponentName ?: return@hookAfter

                applyDPMPackageHiding(
                    methodName,
                    hookData,
                    false,
                ) { result.packageName }
            }

            hookAfter(
                DEVICE_POLICY_MANAGER_CLASS,
                "getActiveAdmins",
            ) { methodName, _, hookData ->
                val callingUid = Binder.getCallingUid()
                if (callingUid == Constants.UID_SYSTEM) return@hookAfter

                logD(TAG) { "@$methodName: query received from $callingUid" }

                val result = hookData.result as? List<ComponentName> ?: return@hookAfter

                val caller = dataHolder.findCallerByUid(callingUid)
                    ?: getPackagesForUidLocal(pms, callingUid).firstOrNull {
                        service.isHookEnabled(it)
                    } ?: return@hookAfter

                val filtered = result.filter { !service.shouldHide(caller, it.packageName) }

                if (filtered.size != result.size) {
                    val amount = result.size - filtered.size
                    logD(TAG) { "@$methodName: $amount entries filtered for $callingUid ($caller)" }
                    val last = lastDPMApp.getAndSet(caller)
                    if (last != caller) logI(TAG) { "@$methodName: query from $caller" }
                    hookData.result = filtered.ifEmpty { null }
                    (result - filtered.toSet()).forEach {
                        dataHolder.putShouldHideUidCache(callingUid, caller, it.packageName)
                    }
                    service.increasePMFilterCount(caller, amount)
                }
            }

            // Owners are hidden in the replies of the service's binder methods, which return the
            // Owners getter value as it is. The Owners getters themselves stay unhooked: the service
            // also reads them for its own checks, where Owners.hasDeviceOwner reads the field and a
            // hidden (null) getter value would be dereferenced. A method a release does not have is
            // skipped by the hooker.
            for (name in OWNER_REPLY_METHODS) {
                hookAfter(
                    DEVICE_POLICY_MANAGER_CLASS,
                    name,
                    hook = ::applyOwnerComponentHiding,
                )
            }
        }
    }

    private fun applyOwnerComponentHiding(
        methodName: String,
        @Suppress("unused") frame: EmulatedStackFrame,
        hookData: HookData,
    ) = applyDPMPackageHiding(
        methodName,
        hookData
    ) { ownerReplyPackage(hookData.result) }

    private inline fun applyDPMPackageHiding(
        methodName: String,
        hookData: HookData,
        valueForHiding: Any? = null,
        getTargetApp: () -> String?,
    )  {
        val callingUid = Binder.getCallingUid()
        if (callingUid == Constants.UID_SYSTEM) return

        logD(TAG) { "@$methodName: query received from $callingUid" }

        hookData.result = replyOrHidden(hookData.result, getTargetApp(), valueForHiding) { targetApp ->
            isHiddenFromUid(methodName, callingUid, targetApp)
        }
    }

    private fun isHiddenFromUid(methodName: String, callingUid: Int, targetApp: String): Boolean {
        if (dataHolder.shouldHideFromUid(callingUid, targetApp) == true) {
            service.increasePMFilterCount(callingUid)
            logD(TAG) { "@$methodName caller cache: $callingUid, target: $targetApp" }
            return true
        }

        val caller = getPackagesForUidLocal(pms, callingUid).firstOrNull {
            service.shouldHide(it, targetApp)
        } ?: return false

        logD(TAG) { "@$methodName: query filtered for $callingUid ($caller)" }
        val last = lastDPMApp.getAndSet(caller)
        if (last != caller) logI(TAG) { "@$methodName: query from $caller" }
        service.increasePMFilterCount(caller)
        dataHolder.putShouldHideUidCache(callingUid, caller, targetApp)
        return true
    }
}

// DevicePolicyManagerService binder methods that return the device or profile owner component
// from Owners as it is (getDeviceOwnerComponentOnUser from Android 15, getProfileOwner up to
// Android 11, the supervision component, one of the two owners, from Android 11)
internal val OWNER_REPLY_METHODS = arrayOf(
    "getDeviceOwnerComponent",
    "getDeviceOwnerComponentOnUser",
    "getProfileOwnerAsUser",
    "getProfileOwner",
    "getProfileOwnerOrDeviceOwnerSupervisionComponent",
)

/** The app an owner reply names, which decides whether it is hidden; null (no owner) is left as it is. */
internal fun ownerReplyPackage(reply: Any?): String? = (reply as? ComponentName)?.packageName

/**
 * The reply of a hooked method: [hiddenReply] when the app the service's [reply] names
 * ([targetApp]) is hidden from the caller, else the reply as it is (also when it names no app).
 */
internal inline fun replyOrHidden(
    reply: Any?,
    targetApp: String?,
    hiddenReply: Any?,
    isHidden: (String) -> Boolean,
): Any? = if (targetApp != null && isHidden(targetApp)) hiddenReply else reply
