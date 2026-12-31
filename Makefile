APP_NAME := DocCompressor

.PHONY: app install run test icon clean

app:
	./scripts/build.sh

install:
	./scripts/build.sh --install

run: app
	open dist/$(APP_NAME).app

test:
	swift test

icon:
	./scripts/make-icon-from-svg.sh

clean:
	rm -rf .build dist
	swift package clean
