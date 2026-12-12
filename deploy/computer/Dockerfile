FROM debian:bookworm-slim AS browser
RUN apt-get update && apt-get install -y --no-install-recommends chromium xvfb xauth openbox x11vnc novnc websockify socat tini ca-certificates fonts-liberation curl && rm -rf /var/lib/apt/lists/*
RUN useradd -m -u 1000 agent
COPY clients/chrome /opt/sat-extension
COPY deploy/computer/start.sh /usr/local/bin/start-computer
USER agent
ENTRYPOINT ["/usr/bin/tini","--","/bin/sh","/usr/local/bin/start-computer"]
FROM debian:bookworm-slim AS egress
RUN apt-get update && apt-get install -y --no-install-recommends squid ca-certificates && rm -rf /var/lib/apt/lists/*
COPY deploy/computer/squid.conf /etc/squid/squid.conf
USER proxy
CMD ["squid","-N","-f","/etc/squid/squid.conf"]
