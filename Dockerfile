###############################################################################
# Dockerfile for benchmark.sh execution
# Description: Creates a container image based on Ubuntu 22.04 that can
#              execute the benchmark script without any additional files
# Usage: docker build -t benchmark-container .
#        docker run benchmark-container
###############################################################################

# Use Ubuntu 22.04 LTS as base image
FROM ubuntu:22.04

# Set environment variable to avoid interactive prompts during package installation
ENV DEBIAN_FRONTEND=noninteractive

# Update package lists and install sysbench
# Install required tools:
# - sysbench: for performance benchmarking
# - coreutils: for basic utilities like date, awk (usually pre-installed)
# Clean up apt cache to reduce image size
RUN apt-get update && \
    apt-get install -y \
    sysbench \
    && rm -rf /var/lib/apt/lists/*

# Create a working directory for the benchmark
WORKDIR /benchmark

# Copy the benchmark script into the container
# This script will be executed when the container starts
COPY benchmark.sh /benchmark/benchmark.sh

# Make the benchmark script executable
RUN chmod +x /benchmark/benchmark.sh

# Set the default command to run when container starts
# This will execute the benchmark script automatically
# The script outputs results to stdout and logs to stderr
CMD ["/benchmark/benchmark.sh"]

###############################################################################
# Build instructions:
# docker build -t benchmark-container .
#
# Run instructions:
# docker run benchmark-container

###############################################################################

