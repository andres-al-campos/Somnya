#!/bin/bash
# Lint: a bookmark is only resolved in a nonisolated function, off the main thread.
#
# Resolving the sync folder's bookmark waits on the network when the folder is an SMB share whose
# Mac is asleep. Done on the main thread as History opened, the tap on History did nothing for a while.

cd "$(dirname "$0")/.."
bad=$(awk '
    /func / { fn = $0; fnline = FNR }
    /resolvingBookmarkData/ && fn !~ /nonisolated/ { print FILENAME ":" FNR ": in " fn }
' $(grep -rl resolvingBookmarkData Sources))
if [ -n "$bad" ]; then
    echo "✗ bookmark-off-main: a bookmark is resolved where it can run on the main thread:"
    echo "$bad" | sed 's/^/    /'
    echo "    Resolve it in a nonisolated function called from Task.detached, as FolderSync.resolve() is."
    exit 1
fi
echo "✓ bookmark-off-main: every bookmark is resolved off the main thread"
