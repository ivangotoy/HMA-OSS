package org.frknkrc44.hma_oss.zygote.hook

import android.os.Build
import androidx.annotation.RequiresApi
import org.frknkrc44.hma_oss.zygote.util.ServiceUtils.getPackageNameFromPackageSettings
import org.frknkrc44.hma_oss.zygote.util.ServiceUtils.getPackagesForUidLocal
import org.frknkrc44.hma_oss.zygote.util.ZLUtils.getArgument
import org.frknkrc44.hma_oss.zygote.util.ZygoteConstants.APPS_FILTER_CLASS

@RequiresApi(Build.VERSION_CODES.R)
class PmsHookTarget30 : PmsHookTarget29N30() {
    override val TAG = "PmsHookTarget30"

    override fun load() {
        super.load()

        hooker.apply {
            // getPackageSetting is not hooked: the package manager passes its result to
            // shouldFilterApplicationLocked, which treats a null setting as visible, so a hidden
            // package skipped the filter below (an exception from getPackageGids, real answers from
            // the key set and target SDK queries). The filter hook hides it on those paths.

            hookBefore(
                APPS_FILTER_CLASS,
                "shouldFilterApplication",
            ) { methodName, frame, returnValue ->
                applyPackageHiding(
                    methodName,
                    returnValue,
                    { frame.getArgument(1) as Int },
                    { getPackageNameFromPackageSettings(frame.getArgument(3)) },
                    ::getPackagesForUidLocal,
                    true,
                )
            }
        }
    }
}
