APP := SleepGuard

.PHONY: build app install clean

build:
	swift build -c release

app:
	./scripts/build-app.sh

install: app
	./scripts/install.sh

clean:
	rm -rf .build build
