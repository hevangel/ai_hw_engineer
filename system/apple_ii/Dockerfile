ARG ENGINEER_IMAGE=ai-hw-engineer:latest
FROM ${ENGINEER_IMAGE}

# Icarus and the packaged VPI helper are installed by the root image.
COPY eda_tools /opt/eda_tools
RUN python3 -B /opt/eda_tools/check_eda_tools.py --tools icarus --work-dir /tmp/iverilog-smoke
