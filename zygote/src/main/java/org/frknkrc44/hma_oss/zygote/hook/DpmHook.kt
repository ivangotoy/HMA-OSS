package org.frknkrc44.hma_oss.zygote.hook

import android.content.ComponentName
import android.os.Binder
import icu.nullptr.hidemyapplist.common.Constants
import org.frknkrc44.hma_oss.zygote.service.ReturnValue
import org.frknkrc44.hma_oss.zygote.util.Logcat.logD
import org.frknkrc44.hma_oss.zygote.util.Logcat.logI
import org.frknkrc44.hma_oss.zygote.util.ServiceUtils.getPackagesForUidLocal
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
                "getActiveAdmins",
            ) { methodName, _, returnValue ->
                val callingUid = Binder.getCallingUid()
                if (callingUid == Constants.UID_SYSTEM) return@hookAfter

                logD(TAG) { "@$methodName: query received from $callingUid" }

                val result = returnValue.result as? List<ComponentName> ?: return@hookAfter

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
                    returnValue.result = activeAdminsReply(filtered)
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
                hookAfter(DEVICE_POLICY_MANAGER_CLASS, name) { methodName, _, returnValue ->
                    applyOwnerReplyHiding(methodName, returnValue)
                }
            }
        }
    }

    private fun applyOwnerReplyHiding(methodName: String, returnValue: ReturnValue) {
        val callingUid = Binder.getCallingUid()
        if (callingUid == Constants.UID_SYSTEM) return

        logD(TAG) { "@$methodName: query received from $callingUid" }

        val owner = returnValue.result as? ComponentName ?: return
        returnValue.result = ownerReply(owner, { it.packageName }) { targetApp ->
            isOwnerHiddenFrom(methodName, callingUid, targetApp)
        }
    }

    private fun isOwnerHiddenFrom(methodName: String, callingUid: Int, targetApp: String): Boolean {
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

    private companion object {
        // DevicePolicyManagerService binder methods that return the device or profile owner component
        // from Owners as it is (getDeviceOwnerComponentOnUser from Android 15, getProfileOwner up to
        // Android 11, the supervision component, one of the two owners, from Android 11)
        val OWNER_REPLY_METHODS = arrayOf(
            "getDeviceOwnerComponent",
            "getDeviceOwnerComponentOnUser",
            "getProfileOwnerAsUser",
            "getProfileOwner",
            "getProfileOwnerOrDeviceOwnerSupervisionComponent",
        )
    }
}

/**
 * An owner reply as the caller may see it: null, the service's own "no owner" reply, when the
 * owner's package is hidden from the caller, else the reply unchanged.
 */
internal fun <T : Any> ownerReply(owner: T, packageOf: (T) -> String?, isHidden: (String) -> Boolean): T? {
    val targetApp = packageOf(owner) ?: return owner
    return if (isHidden(targetApp)) null else owner
}

/**
 * The getActiveAdmins reply once the hidden admins are taken out. DevicePolicyManagerService answers
 * null, not an empty list, when no admin is active: a list with every admin hidden must read the same.
 */
internal fun <T> activeAdminsReply(visible: List<T>): List<T>? = visible.ifEmpty { null }
