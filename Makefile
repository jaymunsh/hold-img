.PHONY: build debug run check check-bundle verify

build:
	./Scripts/build-app.sh release

debug:
	./Scripts/build-app.sh debug

run: build
	open build/HoldImg.app

check:
	./Scripts/test-regressions.sh

check-bundle: build
	python3 Scripts/test-bundle.py

verify:
	$(MAKE) check
	$(MAKE) check-bundle
