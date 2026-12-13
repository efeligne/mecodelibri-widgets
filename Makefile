build-release:
	xcodebuild \
		-scheme widgets \
		-configuration Release \
		-derivedDataPath ./build \
		build
