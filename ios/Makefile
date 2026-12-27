# Retrogram for iOS 6 (armv7). Build: make package FINALPACKAGE=1 (see README)
TARGET := iphone:clang:10.3:6.0
ARCHS = armv7
INSTALL_TARGET_PROCESSES = Retrogram

include $(THEOS)/makefiles/common.mk

APPLICATION_NAME = Retrogram
Retrogram_FILES = $(wildcard Sources/*.m)
Retrogram_FRAMEWORKS = UIKit Foundation Accelerate CoreGraphics QuartzCore CoreText AVFoundation CoreMedia MediaPlayer AssetsLibrary ImageIO SystemConfiguration MapKit CoreLocation
# 1.18.2: anything newer than iOS 6 without a check fails the build.
Retrogram_CFLAGS = -fobjc-arc -ISources -Wunguarded-availability

include $(THEOS_MAKE_PATH)/application.mk

# An IPA for sideloading (AppSync / Filza / ReProvision): make ipa
ipa: all
	@rm -rf .theos/ipa && mkdir -p .theos/ipa/Payload packages
	@cp -R $(THEOS_OBJ_DIR)/Retrogram.app .theos/ipa/Payload/
	@cd .theos/ipa && rm -f ../../packages/Retrogram.ipa && zip -qr ../../packages/Retrogram.ipa Payload
	@echo "==> packages/Retrogram.ipa"
