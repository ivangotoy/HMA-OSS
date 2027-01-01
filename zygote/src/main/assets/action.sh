#!/system/bin/sh

MODDIR="${0%/*}"
APK_FILE="$MODDIR/manager.apk"

# reload module status first (regardless of launch outcome)
sh "$MODDIR/update_desc.sh"
echo "- Updated module status"

# manager.sh prints with the installer's ui_print, which an action does not have
ui_print() { echo "$1"; }

source "$MODDIR/manager.sh"

install_launch_manager
