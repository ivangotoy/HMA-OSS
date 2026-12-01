package org.frknkrc44.hma_oss.zygote.hook

import android.content.ComponentName
import android.content.Intent
import android.content.pm.ResolveInfo
import android.os.Build
import icu.nullptr.hidemyapplist.common.Constants
import icu.nullptr.hidemyapplist.common.Utils.getPackageName
import org.frknkrc44.hma_oss.zygote.util.CollectionUtils.firstOrNullWithType
import org.frknkrc44.hma_oss.zygote.util.CollectionUtils.firstWithType
import org.frknkrc44.hma_oss.zygote.util.Logcat.logD
import org.frknkrc44.hma_oss.zygote.util.Logcat.logV
import org.frknkrc44.hma_oss.zygote.util.ServiceUtils.getPackagesForUidLocal
import org.frknkrc44.hma_oss.zygote.util.ZLUtils.dumpArgs
import org.frknkrc44.hma_oss.zygote.util.ZLUtils.getArgument
import org.frknkrc44.hma_oss.zygote.util.ZLUtils.getObjectField
import org.frknkrc44.hma_oss.zygote.util.ZLUtils.getStaticIntField
import org.frknkrc44.hma_oss.zygote.util.ZLUtils.setObjectField
import org.frknkrc44.hma_oss.zygote.util.ZLUtils.thisObject
import org.frknkrc44.hma_oss.zygote.util.ZygoteConstants.ACTIVITY_STARTER_CLASS
import org.frknkrc44.hma_oss.zygote.util.ZygoteConstants.COMPUTER_ENGINE_CLASS
import org.frknkrc44.hma_oss.zygote.util.ZygoteConstants.PACKAGE_MANAGER_SERVICE_CLASS
import org.frknkrc44.hma_oss.zygote.util.ZygoteConstants.PMS_COMPUTER_ENGINE_CLASS

class ActivityHook : IFrameworkHook {
    override val TAG = "ActivityHook"

    companion object {
        private val fakeReturnCode by lazy {
            getStaticIntField(
                "android.app.ActivityManager",
                "START_CLASS_NOT_FOUND",
            )
        }

        // no activity class can have this name
        private const val UNRESOLVABLE_CLASS = "."
    }

    override fun load() {
        hooker.apply {
            val aPRFClazz = when(Build.VERSION.SDK_INT) {
                Build.VERSION_CODES.Q, Build.VERSION_CODES.R -> PACKAGE_MANAGER_SERVICE_CLASS
                Build.VERSION_CODES.S, Build.VERSION_CODES.S_V2 -> PMS_COMPUTER_ENGINE_CLASS
                else -> COMPUTER_ENGINE_CLASS
            }

            hookAfter(
                aPRFClazz,
                "applyPostResolutionFilter",
            ) { methodName, frame, returnValue ->
                @Suppress("UNCHECKED_CAST") // I know what I do
                val list = returnValue.result as? List<ResolveInfo>
                if (list.isNullOrEmpty()) return@hookAfter

                val callingUid = frame.dumpArgs().firstWithType<Int>()
                if (callingUid == Constants.UID_SYSTEM) return@hookAfter

                val callingApps = getPackagesForUidLocal(pms, callingUid)
                val caller = callingApps.firstOrNull { service.isHookEnabled(it) }
                if (caller != null) {
                    logV(TAG) { "@$methodName: $caller requested a resolve info" }

                    val filteredList = list.filter { resolveInfo ->
                        val targetApp = resolveInfo.getPackageName()

                        logV(TAG) { "@$methodName: Checking $targetApp for $caller" }

                        (!service.shouldHideActivityLaunch(caller, targetApp)).apply {
                            if (!this) {
                                logD(TAG) { "@$methodName: insecure query from $caller, target: $targetApp" }
                            }
                        }
                    }

                    val removed = list.size - filteredList.size
                    if (removed > 0) {
                        returnValue.result = filteredList

                        // one ui uses the list it passed in instead of the returned one,
                        // so drop the entries from that object too
                        (list as? MutableList<ResolveInfo>)?.let {
                            runCatching { it.retainAll(filteredList.toSet()) }
                        }

                        service.increasePMFilterCount(caller, removed)
                    }
                }
            }

            if (!isHookAvailable(aPRFClazz, "applyPostResolutionFilter")) {
                // Try to keep compatibility when InxLocker detected
                val isInxLockerAvailable = pms.isPackageAvailable(
                    "io.github.chimio.inxlocker", 0,
                )

                if (isInxLockerAvailable) {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                        hookBefore(
                            ACTIVITY_STARTER_CLASS,
                            "executeRequest",
                        ) { _, frame, returnValue ->
                            val request = frame.getArgument(1) ?: return@hookBefore
                            val caller = getObjectField(request, "callingPackage") as? String ?: return@hookBefore
                            val intent = getObjectField(request, "intent") as? Intent ?: return@hookBefore
                            val targetApp = intent.component?.packageName

                            if (service.shouldHideActivityLaunch(caller, targetApp)) {
                                logD(TAG) { "@executeRequest: insecure query from $caller, target: ${intent.component}" }
                                // without the resolved activity the starter takes its own path for a
                                // missing one: result code, wait result, RESULT_CANCELED to the caller
                                setObjectField(request, "activityInfo", null)
                                service.increaseALFilterCount(caller)
                            }
                        }
                    } else {
                        hookBefore(
                            ACTIVITY_STARTER_CLASS,
                            "startActivity",
                        ) { _, frame, returnValue ->
                            val args = frame.dumpArgs()
                            val caller = args.firstOrNullWithType<String>() ?: return@hookBefore
                            val intent = args.firstOrNullWithType<Intent>() ?: return@hookBefore
                            val targetApp = intent.component?.packageName

                            if (service.shouldHideActivityLaunch(caller, targetApp)) {
                                logD(TAG) { "@startActivity: insecure query from $caller, target: ${intent.component}" }
                                returnValue.result = fakeReturnCode
                                service.increaseALFilterCount(caller)
                            }
                        }
                    }
                } else {
                    hookBefore(
                        ACTIVITY_STARTER_CLASS,
                        "execute",
                    ) { _, frame, returnValue ->
                        val request = getObjectField(frame.thisObject, "mRequest") ?: return@hookBefore
                        val caller = getObjectField(request, "callingPackage") as? String ?: return@hookBefore
                        val intent = getObjectField(request, "intent") as? Intent ?: return@hookBefore
                        val targetApp = intent.component?.packageName

                        if (service.shouldHideActivityLaunch(caller, targetApp)) {
                            logD(TAG) { "@executeRequest: insecure query from $caller, target: ${intent.component}" }
                            if (redirectsHiddenStart(targetApp, getObjectField(request, "activityInfo") != null)) {
                                // the starter resolves the intent itself: a class that does not exist
                                // makes it take its own path for a missing activity (result code,
                                // wait result, RESULT_CANCELED to the caller)
                                intent.component = ComponentName(targetApp!!, UNRESOLVABLE_CLASS)
                            } else {
                                returnValue.result = fakeReturnCode
                            }
                            service.increaseALFilterCount(caller)
                        }
                    }
                }
            }
        }
    }
}

/**
 * Whether the execute fallback points a hidden start at a class that cannot exist, so the starter
 * answers as for a missing activity: only while the starter still has to resolve the intent.
 */
internal fun redirectsHiddenStart(targetApp: String?, activityResolved: Boolean) =
    targetApp != null && !activityResolved
