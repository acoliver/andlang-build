#!/bin/sh
# Prints the machine a test run is on: OS, CPU, cores, memory, the C
# compiler, the free space where the store will be, and the load. CI runs
# it first in every job, so each run records its own reference machine
# (docs/design/reference-machines.md).
set -u
echo "machine    $(uname -srm)"
case "$(uname -s)" in
Darwin)
    echo "os         macOS $(sw_vers -productVersion) ($(sw_vers -buildVersion))"
    echo "cpu        $(/usr/sbin/sysctl -n machdep.cpu.brand_string), $(/usr/sbin/sysctl -n hw.ncpu) cores"
    echo "memory     $(( $(/usr/sbin/sysctl -n hw.memsize) / 1073741824 )) GiB"
    ;;
Linux)
    . /etc/os-release 2>/dev/null && echo "os         ${PRETTY_NAME:-Linux}"
    model=$(grep -m1 -E '^(model name|Model)' /proc/cpuinfo | cut -d: -f2- | sed 's/^ *//')
    echo "cpu        ${model:-unknown}, $(nproc) cores"
    echo "memory     $(( $(grep MemTotal /proc/meminfo | awk '{print $2}') / 1048576 )) GiB"
    ;;
esac
compiler=$(cc --version 2>/dev/null | head -1)
echo "cc         ${compiler:-unknown}"
free=$(df -Pk "${TMPDIR:-/tmp}" | awk 'NR==2 {printf "%d GiB in %s", $4 / 1048576, $6}')
echo "free       ${free:-unknown}"
load=$(uptime | sed 's/.*load average[s]*: *//')
echo "load       ${load:-unknown}"
