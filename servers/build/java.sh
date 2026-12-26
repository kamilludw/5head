#!/bin/sh
# Builds the named services for java and java-aot. Runs inside the 5head image.
# NO_AOT=1 leaves java-aot out, which takes minutes.
set -e
for service; do
  case $service in
    exchange) sources=/repo/exchange/java out=/repo/out/exchange ;;
    *) sources="/repo/servers/http/java /repo/servers/$service/java" out=/repo/out/servers/$service ;;
  esac
  if grep -rnE 'Unsafe|jdk\.incubator|SuppressWarnings|java\.lang\.foreign' $sources; then exit 1; fi
  tmp=/tmp/java/$service
  rm -rf $tmp
  mkdir -p $tmp $out/java
  files=$(find $sources -name '*.java')

  javac -Xlint:all -Werror -cp '/opt/java-libs/*' -d $tmp/java $files
  jar --create --file $tmp/main.jar -C $tmp/java .
  cp $tmp/main.jar $out/java/main.jar

  [ -z "$NO_AOT" ] || continue
  /opt/graalvm/bin/javac -cp '/opt/java-libs/*' -d $tmp/java-aot $files
  # The sources hold META-INF, which lists what is reached by reflection.
  /opt/graalvm/bin/native-image -Werror -cp "$tmp/java-aot:$(echo $sources | tr ' ' :):/opt/java-libs/*" -o $tmp/main Main
  cp $tmp/main $out/java-aot
done
