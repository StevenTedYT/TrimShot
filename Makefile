.PHONY: build debug run clean

build:
	./scripts/build-app.sh

debug:
	CONFIG=debug ./scripts/build-app.sh

run: build
	-pkill -x TrimShot
	open build/TrimShot.app

clean:
	rm -rf .build build
