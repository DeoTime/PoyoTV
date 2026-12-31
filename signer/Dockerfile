# zsign signs an iPad app without a Mac. It is built from one known commit (v1.1.3).
FROM python:3.13-slim-bookworm AS build
RUN apt-get update && apt-get install -y --no-install-recommends git g++ make pkg-config libssl-dev zlib1g-dev libminizip-dev ca-certificates
RUN git init -q /zsign && cd /zsign \
  && git fetch -q --depth 1 https://github.com/zhlynn/zsign.git 9299685bab7ef99827e06e5dfda93af747386590 && git checkout -q FETCH_HEAD \
  && cd build/linux && make -j2

FROM python:3.13-slim-bookworm
RUN apt-get update && apt-get install -y --no-install-recommends openssl libminizip1 zlib1g ca-certificates && rm -rf /var/lib/apt/lists/*
COPY --from=build /zsign/bin/zsign /usr/local/bin/zsign
COPY sign.py serve.py /app/
WORKDIR /tmp
# Read by another user than the one who copied them here, whatever their permissions were.
RUN chmod -R a+rX /app
