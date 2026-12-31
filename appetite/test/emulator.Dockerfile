# The service image with AWS's Lambda runtime interface emulator in it, for tests.
ARG APPETITE
ARG TARGETARCH
FROM ${APPETITE} AS arm64
ADD --checksum=sha256:65ade4687c22c308ff7acac6974d088d8aafaadea59e61985a083bad86f921d2 --chmod=755 https://github.com/aws/aws-lambda-runtime-interface-emulator/releases/download/v1.38/aws-lambda-rie-arm64 /emulator
FROM ${APPETITE} AS amd64
ADD --checksum=sha256:5ccd1df155e92aa3eb055e60fba492afdebf424626a7983b13a39aa5c2b71616 --chmod=755 https://github.com/aws/aws-lambda-runtime-interface-emulator/releases/download/v1.38/aws-lambda-rie /emulator
FROM ${TARGETARCH}
