set -eu
cd "$(dirname "$0")/../../../.."
tmp=$(mktemp -d)
export CLANG_MODULE_CACHE_PATH="$tmp/cache"
trap 'rm -rf "$tmp"' EXIT
swiftc -swift-version 6 Sources/EasyFlow/Edge/PanelStateMachine.swift Sources/EasyFlow/Models/ReorderLogic.swift Sources/EasyFlow/Reminders/ReminderReconciliation.swift docs/audits/easyflow-ux/diagnostics/main.swift -o "$tmp/probe"
"$tmp/probe"
