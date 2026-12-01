#!/bin/sh
# Ejecutar desde cualquier directorio. No hace deploy, push ni operaciones cloud.
set -u
qa_exit=0
qa_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
cd "$qa_root" || exit 1
qa_output="validation/sprints_6_7_8/rerun-$(TZ=America/Santiago date +%Y%m%d-%H%M%S)"
mkdir -p "$qa_output"
flutter analyze > "$qa_output/analyze.log" 2>&1
qa_status=$?
[ "$qa_status" -eq 0 ] || qa_exit=1
printf 'analyze exit=%s\n' "$qa_status" >> "$qa_output/results.txt"
flutter test --reporter expanded > "$qa_output/flutter.log" 2>&1
qa_status=$?
[ "$qa_status" -eq 0 ] || qa_exit=1
printf 'flutter test exit=%s\n' "$qa_status" >> "$qa_output/results.txt"
if lsof -nP -iTCP:8080 -iTCP:9099 -sTCP:LISTEN > /dev/null 2>&1; then
  qa_exit=1
  printf 'Emuladores omitidos: 8080/9099 ocupados; no interferir con otras suites.\n' >> "$qa_output/results.txt"
else
  if [ -d /opt/homebrew/opt/openjdk@21/libexec/openjdk.jdk/Contents/Home ]; then
    export JAVA_HOME=/opt/homebrew/opt/openjdk@21/libexec/openjdk.jdk/Contents/Home
    export PATH="$JAVA_HOME/bin:$PATH"
  fi
  firebase emulators:exec --project demo-vigoriafit --only auth,firestore \
    'node --test --test-concurrency=1 test/firestore/*.test.cjs' \
    > "$qa_output/rules.log" 2>&1
  qa_status=$?
  [ "$qa_status" -eq 0 ] || qa_exit=1
  printf 'rules exit=%s\n' "$qa_status" >> "$qa_output/results.txt"
fi
cat "$qa_output/results.txt"
printf 'Evidencia: %s\n' "$qa_output"
exit "$qa_exit"
