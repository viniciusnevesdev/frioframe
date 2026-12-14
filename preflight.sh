#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc ManualModel.swift ShutterGuide.swift ManualModelTests.swift -o "$work/manual"; "$work/manual"
swiftc PreviewPolicy.swift PreviewPolicyTests.swift -o "$work/preview"; "$work/preview"
swiftc PreviewPolicy.swift RecordingInteraction.swift RecordingInteractionTests.swift -o "$work/interaction"; "$work/interaction"
swiftc -frontend -parse CapturePrototype.swift CameraScreen.swift PreviewSurface.swift FrioFrameApp.swift Diagnostics.swift
bash -n build-ipa.sh
