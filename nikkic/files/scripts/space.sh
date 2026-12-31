#!/bin/sh

# check_space <directory> <bytes> [<directory> <bytes>]...
# Needs are added up per filesystem, so /tmp and /var/run sharing one tmpfs
# are only counted against it once. 1 MiB per filesystem is kept spare.
check_space() {
	SPACE_ERROR=$(
		while [ "$#" -ge 2 ]; do
			df -Pk "$1" 2>/dev/null | awk -v dir="$1" -v need="$2" 'NR == 2 { print $1, $4, int((need + 1023) / 1024), dir }'
			shift 2
		done | awk '
			{ free[$1] = $2; need[$1] += $3; dir[$1] = $4 }
			END {
				if (NR == 0) { print "Cannot determine free space."; exit 1 }
				for (dev in need) if (free[dev] < need[dev] + 1024) {
					printf "Not enough free space in %s (need %d KiB, available %d KiB).\n", dir[dev], need[dev] + 1024, free[dev]
					exit 1
				}
			}'
	)
}
