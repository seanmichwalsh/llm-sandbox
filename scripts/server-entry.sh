#!/bin/sh
# Forwards the model socket to Radiance, which can only listen on TCP, then
# starts Radiance with the given arguments.
rm -f /run/model/model.sock
LD_LIBRARY_PATH=/opt/socat/lib /opt/socat/socat \
    UNIX-LISTEN:/run/model/model.sock,fork TCP:127.0.0.1:8000 2>>/tmp/socat.log &
exec radiance "$@"
