# AWS Emulator (https://github.com/aws/aws-emulator) in a container.
# Built on demand by scripts/aws-emulator.sh (`aws-emulator.sh build`).
# The emulator binds 0.0.0.0 *inside* the container so the published port works;
# aws-emulator.sh publishes it on 127.0.0.1 only, so it is not reachable from
# other machines.
FROM public.ecr.aws/amazonlinux/amazonlinux:2023-minimal

# Set automatically by BuildKit/Finch (amd64 or arm64); map to the RPM arch name
ARG TARGETARCH
RUN case "${TARGETARCH:-$(uname -m)}" in \
        amd64|x86_64)  echo x86_64  > /tmp/rpmarch ;; \
        arm64|aarch64) echo aarch64 > /tmp/rpmarch ;; \
        *) echo "Unsupported arch: ${TARGETARCH}" >&2; exit 1 ;; \
    esac \
    && curl -fsSL -o /tmp/aws-emulator.rpm \
        "https://downloads.aws.com/aws-emulator/packages/aws-emulator/LTS/latest/aws-emulator-$(cat /tmp/rpmarch).rpm" \
    && rpm -i /tmp/aws-emulator.rpm \
    && rm -f /tmp/aws-emulator.rpm /tmp/rpmarch \
    && mkdir -p /home/emulator && chown 1000 /home/emulator

USER 1000
ENV HOME=/home/emulator
EXPOSE 9297
ENTRYPOINT ["aws-emulator", "-b", "0.0.0.0"]
