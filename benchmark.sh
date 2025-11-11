#!/bin/bash

###############################################################################
# Script: benchmark.sh
# Description: Performs performance benchmarks using sysbench
# Benchmarks: CPU, Memory, Random Disk Read, Sequential Disk Read
# Output: CSV format with timestamp and measurements
###############################################################################

set -e  # Exit on any error

###############################################################################
# Step 1: Check and install sysbench if not present
###############################################################################

# Check if sysbench is installed by verifying the command exists
if ! command -v sysbench &> /dev/null; then
    # sysbench not found, install it
    echo "sysbench not found, installing..." >&2
    sudo apt update && sudo apt install -y sysbench >&2
    echo "sysbench installed successfully" >&2
else
    echo "sysbench is already installed" >&2
fi

###############################################################################
# Step 2: Configuration variables
###############################################################################

# Duration for each benchmark in seconds
DURATION=60

# Temporary file for disk benchmarks
DISK_FILE="test_file"
DISK_FILE_SIZE="1G"  # 1 GB file size

echo "Starting benchmarks..." >&2
echo "Each benchmark will run for $DURATION seconds" >&2

###############################################################################
# Step 3: CPU Benchmark
###############################################################################

echo "Running CPU benchmark..." >&2

# Run CPU benchmark: tests prime number calculation
# --cpu-max-prime: maximum prime number to calculate (higher = more work)
# --time: duration of the test in seconds
# Output: events per second (higher is better)
CPU_OUTPUT=$(sysbench cpu --cpu-max-prime=20000 --time=$DURATION run 2>&1)

# Extract events per second from output using grep and awk
# Look for line containing "events per second:" and extract the numeric value
CPU_RESULT=$(echo "$CPU_OUTPUT" | grep "events per second:" | awk '{print $4}')

echo "CPU benchmark completed: $CPU_RESULT events/s" >&2

###############################################################################
# Step 4: Memory Benchmark
###############################################################################

echo "Running Memory benchmark..." >&2

# Run memory benchmark: tests sequential memory read/write operations
# --memory-block-size: size of each memory block transfer (4KB as required)
# --memory-total-size: total amount of memory to transfer (100TB as required)
# --memory-oper: operation type (read, write, or both)
# --time: duration of the test in seconds
# Output: throughput in MiB/s (higher is better)
MEMORY_OUTPUT=$(sysbench memory \
    --memory-block-size=4K \
    --memory-total-size=100T \
    --memory-oper=read \
    --time=$DURATION run 2>&1)

# Extract MiB/s from output
# Look for line containing "transferred (" and extract MiB/sec value
MEMORY_RESULT=$(echo "$MEMORY_OUTPUT" | grep "transferred (" | awk '{print $4}' | sed 's/(//')

echo "Memory benchmark completed: $MEMORY_RESULT MiB/s" >&2

###############################################################################
# Step 5: Prepare disk benchmark file
###############################################################################

echo "Preparing disk benchmark file..." >&2

# Prepare file for disk benchmarks
# --file-num: number of files to create (1 file as required)
# --file-total-size: total size of all files (1GB as required)
sysbench fileio \
    --file-num=1 \
    --file-total-size=$DISK_FILE_SIZE \
    prepare > /dev/null 2>&1

echo "Disk benchmark file prepared" >&2

###############################################################################
# Step 6: Random Disk Read Benchmark
###############################################################################

echo "Running Random Disk Read benchmark..." >&2

# Run random read disk benchmark
# --file-num: number of files to use
# --file-total-size: total size of files
# --file-test-mode: type of I/O operation (rndrdrandom read)
# --file-extra-flags: direct - bypass OS cache for direct disk access
# --time: duration of the test in seconds
DISK_RAND_OUTPUT=$(sysbench fileio \
    --file-num=1 \
    --file-total-size=$DISK_FILE_SIZE \
    --file-test-mode=rndrd \
    --file-extra-flags=direct \
    --time=$DURATION run 2>&1)

# Extract throughput in MiB/s
# Look for "read, MiB/s:" line and extract the value
DISK_RAND_RESULT=$(echo "$DISK_RAND_OUTPUT" | grep "read, MiB/s:" | awk '{print $3}')

echo "Random Disk Read benchmark completed: $DISK_RAND_RESULT MiB/s" >&2

###############################################################################
# Step 7: Sequential Disk Read Benchmark
###############################################################################

echo "Running Sequential Disk Read benchmark..." >&2

# Run sequential read disk benchmark
# --file-test-mode: seqrd - sequential read operation
# All other parameters same as random read
DISK_SEQ_OUTPUT=$(sysbench fileio \
    --file-num=1 \
    --file-total-size=$DISK_FILE_SIZE \
    --file-test-mode=seqrd \
    --file-extra-flags=direct \
    --time=$DURATION run 2>&1)

# Extract throughput in MiB/s
DISK_SEQ_RESULT=$(echo "$DISK_SEQ_OUTPUT" | grep "read, MiB/s:" | awk '{print $3}')

echo "Sequential Disk Read benchmark completed: $DISK_SEQ_RESULT MiB/s" >&2

###############################################################################
# Step 8: Cleanup disk benchmark files
###############################################################################

echo "Cleaning up disk benchmark files..." >&2

# Remove test files created by sysbench
sysbench fileio \
    --file-num=1 \
    --file-total-size=$DISK_FILE_SIZE \
    cleanup > /dev/null 2>&1

echo "Cleanup completed" >&2

###############################################################################
# Step 9: Output results in CSV format to stdout
###############################################################################

# Get current Unix epoch timestamp (seconds since 1970-01-01 00:00:00 UTC)
TIMESTAMP=$(date +%s)

# Output single line with all results in CSV format
# Format: timestamp,cpu,mem,diskRand,diskSeq
echo "$TIMESTAMP,$CPU_RESULT,$MEMORY_RESULT,$DISK_RAND_RESULT,$DISK_SEQ_RESULT"

echo "Benchmark completed successfully" >&2

