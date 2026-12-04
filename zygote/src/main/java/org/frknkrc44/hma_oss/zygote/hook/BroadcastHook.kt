package org.frknkrc44.hma_oss.zygote.hook

import android.content.ComponentName
import android.content.Intent
import android.os.Build
import com.v7878.unsafe.Reflection
import com.v7878.unsafe.invoke.EmulatedStackFrame
import org.frknkrc44.hma_oss.zygote.service.HookData
import org.frknkrc44.hma_oss.zygote.service.SystemServerHook
import org.frknkrc44.hma_oss.zygote.util.Logcat.logD
import org.frknkrc44.hma_oss.zygote.util.Logcat.logI
import org.frknkrc44.hma_oss.zygote.util.ZLUtils.dumpArgs
import org.frknkrc44.hma_oss.zygote.util.ZLUtils.getArgument
import org.frknkrc44.hma_oss.zygote.util.ZLUtils.getObjectField
import org.frknkrc44.hma_oss.zygote.util.ZLUtils.setArgument
import org.frknkrc44.hma_oss.zygote.util.ZygoteConstants.ACTION_USB_STATE
import org.frknkrc44.hma_oss.zygote.util.ZygoteConstants.ACTIVITY_MANAGER_SERVICE_CLASS
import org.frknkrc44.hma_oss.zygote.util.ZygoteConstants.BROADCAST_CONTROLLER_CLASS
import org.frknkrc44.hma_oss.zygote.util.ZygoteConstants.BROADCAST_QUEUE_CLASS
import org.frknkrc44.hma_oss.zygote.util.ZygoteConstants.BROADCAST_QUEUE_IMPL_CLASS
import org.frknkrc44.hma_oss.zygote.util.ZygoteConstants.BROADCAST_RECORD_CLASS
import org.frknkrc44.hma_oss.zygote.util.ZygoteConstants.BROADCAST_SKIP_POLICY_CLASS
import org.frknkrc44.hma_oss.zygote.util.ZygoteConstants.USB_FUNCTION_ADB
import java.lang.reflect.Method
import java.lang.reflect.Modifier

class BroadcastHook : IFrameworkHook {
    override val TAG = "BroadcastHook"

    override fun load() {
        hooker.apply {
            // The legacy queues: there a record without receivers is finished like one sent to no
            // receiver. The per-process queues (the default from Android 14, the only kind from 15)
            // count a receiver as finished only when the queue itself moves it to a terminal state,
            // so they are not given a record without receivers: below, the skip policy they ask for
            // every receiver skips it, and the queue finishes it like one a permission keeps out.
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.VANILLA_ICE_CREAM) {
                val targetClass = if (Build.VERSION.SDK_INT < Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                    BROADCAST_QUEUE_CLASS
                } else {
                    BROADCAST_QUEUE_IMPL_CLASS
                }

                for (name in LEGACY_QUEUE_ENTRY_METHODS) {
                    hookBefore(
                        targetClass,
                        name,
                        hook = ::enqueueBroadcastLocked,
                    )
                }
            }

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                // asked at enqueue from Android 16 (by a flag on 16); not declared before
                hookBefore(
                    BROADCAST_SKIP_POLICY_CLASS,
                    "shouldSkipAtEnqueueMessage",
                    hook = ::skipHiddenReceiver,
                )

                // asked at enqueue up to Android 16 and before delivery; the name has private
                // overloads with as many parameters, so the method is taken by its parameter types
                val skipMessage = runCatching {
                    publicSkipMessageMethod(
                        Reflection.getDeclaredMethods(
                            SystemServerHook.classLoader.loadClass(BROADCAST_SKIP_POLICY_CLASS)
                        ),
                        SystemServerHook.classLoader.loadClass(BROADCAST_RECORD_CLASS),
                    )
                }.getOrNull()

                if (skipMessage != null) {
                    addHookOnMethod(skipMessage) { original, frame ->
                        hookBeforeCommon(skipMessage.name, original, frame, ::skipHiddenReceiver)
                    }
                } else {
                    logI(TAG) { "$BROADCAST_SKIP_POLICY_CLASS.shouldSkipMessage(BroadcastRecord, Object) not found, not hooked" }
                }
            }

            // replace USB state receiver
            hookBefore(
                arrayOf(BROADCAST_CONTROLLER_CLASS, ACTIVITY_MANAGER_SERVICE_CLASS),
                arrayOf("broadcastIntentLocked"),
            ) { _, frame, _ ->
                val args = frame.dumpArgs()
                val index = args.indexOfFirst { it is Intent }
                if (index < 0) return@hookBefore
                // the broadcast goes on with a changed copy: the Intent belongs to the sender, and
                // UsbDeviceManager keeps it to compare the next USB state with
                changeUsbStateBroadcast(args[index] as Intent)?.let { frame.setArgument(index, it) }
            }
        }
    }

    private fun enqueueBroadcastLocked(
        methodName: String,
        frame: EmulatedStackFrame,
        @Suppress("unused") hookData: HookData,
    ) {
        val record = frame.getArgument(1) ?: return
        val caller = getObjectField(record, "callerPackage") as? String ?: return
        val component = getObjectField(record, "targetComp") as? ComponentName ?: return
        val targetApp = component.packageName
        val receivers = runCatching {
            getObjectField(record, "receivers") as? List<*>
        }.getOrNull()

        // ignore the broadcasts for replacement if they have no receivers
        if (receivers.isNullOrEmpty()) return

        if (service.shouldHideActivityLaunch(caller, targetApp)) {
            logD(TAG) { "@$methodName: insecure query from $caller, target: $component" }

            (receivers as MutableList<*>).clear()

            service.increaseALFilterCount(caller)
        }
    }

    private fun skipHiddenReceiver(
        methodName: String,
        frame: EmulatedStackFrame,
        hookData: HookData,
    ) {
        val record = frame.getArgument(1) ?: return
        // judged by the record, as on the legacy queues: only a broadcast sent to a component
        val component = getObjectField(record, "targetComp") as? ComponentName ?: return
        val caller = getObjectField(record, "callerPackage") as? String ?: return

        val reason = hiddenReceiverSkipReason(caller, component.packageName) { from, to ->
            service.shouldHideActivityLaunch(from, to)
        } ?: return

        logD(TAG) { "@$methodName: insecure query from $caller, target: $component" }
        hookData.result = reason
        service.increaseALFilterCount(caller)
    }

    private fun changeUsbStateBroadcast(intent: Intent): Intent? {
        if (config.disableActivityLaunchProtection) return null

        if (intent.action != ACTION_USB_STATE || !intent.hasExtra(USB_FUNCTION_ADB)) return null
        return Intent(intent).apply { removeExtra(USB_FUNCTION_ADB) }
    }
}

/**
 * The legacy queue methods a record enters the queue through: the two enqueue methods and the two
 * replace methods, through which a record with FLAG_RECEIVER_REPLACE_PENDING takes the place of an
 * equal queued one without passing the enqueue methods.
 */
internal val LEGACY_QUEUE_ENTRY_METHODS = arrayOf(
    "enqueueParallelBroadcastLocked",
    "enqueueOrderedBroadcastLocked",
    "replaceParallelBroadcastLocked",
    "replaceOrderedBroadcastLocked",
)

/** The skip reason the queue records for a receiver hidden from the sender, without naming the module. */
internal const val HIDDEN_RECEIVER_SKIP_REASON = "receiver not visible to the sender"

/**
 * The skip policy answer for a receiver of a broadcast [caller] sent to a component of [targetApp]:
 * a skip reason when the target is hidden from the caller, else null (the policy then decides).
 */
internal inline fun hiddenReceiverSkipReason(
    caller: String?,
    targetApp: String?,
    shouldHide: (caller: String, targetApp: String) -> Boolean,
): String? = if (caller != null && targetApp != null && shouldHide(caller, targetApp)) {
    HIDDEN_RECEIVER_SKIP_REASON
} else {
    null
}

/** The public BroadcastSkipPolicy.shouldSkipMessage(BroadcastRecord, Object) among the declared [methods]. */
internal fun publicSkipMessageMethod(methods: Array<Method>, recordClass: Class<*>): Method? = methods.firstOrNull {
    it.name == "shouldSkipMessage" && Modifier.isPublic(it.modifiers) &&
            it.parameterTypes.contentEquals(arrayOf(recordClass, Any::class.java))
}
