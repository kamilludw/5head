#!/bin/sh
# Builds the named services, of exchange, bid, push and tiny, in C#. Runs inside the 5head image.
set -e
for service; do
  case $service in
    exchange) project=/repo/exchange/csharp/Exchange.csproj out=/repo/out/exchange ;;
    *) project=/repo/servers/http/csharp/Services.csproj out=/repo/out/servers/$service ;;
  esac
  tmp=/tmp/csharp-out/$service
  # By way of /tmp, as Go once left a truncated executable on the macOS bind mount.
  dotnet build $project -c Release -p:Id=$service -o $tmp/jit --nologo -v quiet
  dotnet publish $project -c Release -p:Id=$service -p:PublishAot=true -o $tmp/aot --nologo -v quiet
  mkdir -p $out/csharp
  cp $tmp/jit/*.dll $tmp/jit/main.runtimeconfig.json $tmp/jit/main.deps.json $out/csharp
  cp $tmp/aot/main $out/csharp-aot
done
