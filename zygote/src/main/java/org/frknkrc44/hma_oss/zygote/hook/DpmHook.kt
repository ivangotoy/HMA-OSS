package org.frknkrc44.hma_oss.zygote.hook

import android.content.ComponentName
import android.os.Binder
import icu.nullptr.hidemyapplist.common.Constants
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
        }
    }
}

/**
 * The getActiveAdmins reply once the hidden admins are taken out. DevicePolicyManagerService answers
 * null, not an empty list, when no admin is active: a list with every admin hidden must read the same.
 */
internal fun <T> activeAdminsReply(visible: List<T>): List<T>? = visible.ifEmpty { null }
