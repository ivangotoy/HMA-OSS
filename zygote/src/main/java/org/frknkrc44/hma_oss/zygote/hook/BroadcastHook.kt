package org.frknkrc44.hma_oss.zygote.hook

import android.content.Intent
import org.frknkrc44.hma_oss.zygote.util.ZLUtils.dumpArgs
import org.frknkrc44.hma_oss.zygote.util.ZLUtils.setArgument
import org.frknkrc44.hma_oss.zygote.util.ZygoteConstants.ACTION_USB_STATE
import org.frknkrc44.hma_oss.zygote.util.ZygoteConstants.ACTIVITY_MANAGER_SERVICE_CLASS
import org.frknkrc44.hma_oss.zygote.util.ZygoteConstants.BROADCAST_CONTROLLER_CLASS
import org.frknkrc44.hma_oss.zygote.util.ZygoteConstants.USB_FUNCTION_ADB

class BroadcastHook : IFrameworkHook {
    override val TAG = "BroadcastHook"

    override fun load() {
        hooker.apply {
            // Broadcasts to a hidden receiver are not rewritten: pointing the record's intent at a
            // made-up package did not stop the delivery (the queues put the receiver's component
            // back and skip nothing by package) and showed the module's package name to the
            // receiver and in the sender's ordered result.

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

    private fun changeUsbStateBroadcast(intent: Intent): Intent? {
        if (config.disableActivityLaunchProtection) return null

        if (intent.action != ACTION_USB_STATE || !intent.hasExtra(USB_FUNCTION_ADB)) return null
        return Intent(intent).apply { removeExtra(USB_FUNCTION_ADB) }
    }
}
