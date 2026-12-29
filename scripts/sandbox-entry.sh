#!/bin/sh
# Forwards the container's local ports to the mounted model and proxy sockets,
# then runs the given command.
socat TCP-LISTEN:18080,bind=127.0.0.1,fork,reuseaddr UNIX-CONNECT:/run/model/model.sock 2>>/tmp/socat.log &
socat TCP-LISTEN:13128,bind=127.0.0.1,fork,reuseaddr UNIX-CONNECT:/run/proxy/proxy.sock 2>>/tmp/socat.log &
exec "$@"
