set -eu
cd "$(dirname "$0")/../../../.."
tmp=$(mktemp -d)
export CLANG_MODULE_CACHE_PATH="$tmp/cache"
export PATH=/workspace/.easyflow-tools/swift-6.2.3-RELEASE-ubuntu24.04/usr/bin:$PATH
swiftc -swift-version 6 Sources/EasyFlow/Edge/PanelStateMachine.swift Sources/EasyFlow/Models/ReorderLogic.swift Sources/EasyFlow/Reminders/ReminderReconciliation.swift docs/audits/easyflow-ux/diagnostics/main.swift -o "$tmp/probe"
"$tmp/probe"
