package org.frknkrc44.hma_oss.zygote.hook

import android.content.ComponentName
import android.content.Intent
import android.os.Build
import com.v7878.unsafe.invoke.EmulatedStackFrame
import org.frknkrc44.hma_oss.zygote.service.HookData
import org.frknkrc44.hma_oss.zygote.util.Logcat.logD
import org.frknkrc44.hma_oss.zygote.util.ZLUtils.dumpArgs
import org.frknkrc44.hma_oss.zygote.util.ZLUtils.getArgument
import org.frknkrc44.hma_oss.zygote.util.ZLUtils.getObjectField
import org.frknkrc44.hma_oss.zygote.util.ZLUtils.setArgument
import org.frknkrc44.hma_oss.zygote.util.ZygoteConstants.ACTION_USB_STATE
import org.frknkrc44.hma_oss.zygote.util.ZygoteConstants.ACTIVITY_MANAGER_SERVICE_CLASS
import org.frknkrc44.hma_oss.zygote.util.ZygoteConstants.BROADCAST_CONTROLLER_CLASS
import org.frknkrc44.hma_oss.zygote.util.ZygoteConstants.BROADCAST_QUEUE_CLASS
import org.frknkrc44.hma_oss.zygote.util.ZygoteConstants.BROADCAST_QUEUE_IMPL_CLASS
import org.frknkrc44.hma_oss.zygote.util.ZygoteConstants.USB_FUNCTION_ADB

class BroadcastHook : IFrameworkHook {
    override val TAG = "BroadcastHook"

    override fun load() {
        hooker.apply {
            // Only the legacy queues: there a record without receivers is finished like one sent
            // to no receiver. The per-process queues (BroadcastProcessQueue, the only kind from
            // Android 15) stay unhooked: they count a receiver as finished only when it moves to a
            // terminal state inside the queue, so a receiver marked skipped before it is enqueued
            // never finishes its record and the sender never gets a result.
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.VANILLA_ICE_CREAM) {
                val targetClass = if (Build.VERSION.SDK_INT < Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                    BROADCAST_QUEUE_CLASS
                } else {
                    BROADCAST_QUEUE_IMPL_CLASS
                }

                hookBefore(
                    targetClass,
                    "enqueueParallelBroadcastLocked",
                    hook = ::enqueueBroadcastLocked,
                )

                hookBefore(
                    targetClass,
                    "enqueueOrderedBroadcastLocked",
                    hook = ::enqueueBroadcastLocked,
                )

                // with FLAG_RECEIVER_REPLACE_PENDING a record takes the place of an equal queued
                // one through these, without passing the enqueue methods above
                hookBefore(
                    targetClass,
                    "replaceParallelBroadcastLocked",
                    hook = ::enqueueBroadcastLocked,
                )

                hookBefore(
                    targetClass,
                    "replaceOrderedBroadcastLocked",
                    hook = ::enqueueBroadcastLocked,
                )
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

    private fun changeUsbStateBroadcast(intent: Intent): Intent? {
        if (config.disableActivityLaunchProtection) return null

        if (intent.action != ACTION_USB_STATE || !intent.hasExtra(USB_FUNCTION_ADB)) return null
        return Intent(intent).apply { removeExtra(USB_FUNCTION_ADB) }
    }
}
