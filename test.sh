#!/bin/sh
# Xcode 없이 Command Line Tools만으로 테스트를 돌리기 위한 플러그인 경로 지정
cd "$(dirname "$0")" && exec swift test \
  -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing "$@"
