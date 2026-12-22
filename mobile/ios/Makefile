# SwiftPM evaluates the geolocator package manifest in the build environment.
export BYPASS_PERMISSION_LOCATION_ALWAYS := 1
FLUTTER ?= flutter

.PHONY: build run
build:
	cd .. && $(FLUTTER) build ios $(FLUTTER_ARGS)

run:
	cd .. && $(FLUTTER) run $(FLUTTER_ARGS)