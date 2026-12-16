ARCHS = arm64
ifeq ($(SIMULATOR),1)
	TARGET = simulator:clang:latest:15.0
else
	ifeq ($(THEOS_PACKAGE_SCHEME),rootless)
		TARGET = iphone:clang:latest:15.0
	else ifeq ($(THEOS_PACKAGE_SCHEME),roothide)
		TARGET = iphone:clang:latest:15.0
	else
		TARGET = iphone:clang:latest:11.0
	endif
endif

INSTALL_TARGET_PROCESSES = YouTube

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = YouTubeLegacy

$(TWEAK_NAME)_FILES = Tweak.x ElementLayout.x Appearance.x Comments.x Compatibility.x Icons.x Menu.x Playback.x POTokenMinter.m SABRBody.m YTLProtobuf.m Shorts.x SlimMetadata.x StreamSpoof.x WidgetKitExtension.x \
	$(wildcard SABR/*.m) $(wildcard SABR/http/*.m)
$(TWEAK_NAME)_CFLAGS = -fobjc-arc -ISABR -ISABR/http -Wno-deprecated-declarations
$(TWEAK_NAME)_FRAMEWORKS = UIKit Foundation CFNetwork Security

SABR_MRC_FILES = $(filter-out SABR/TRSabrStream.m SABR/TRSabrRequest.m,$(wildcard SABR/*.m)) $(wildcard SABR/http/*.m)
$(foreach f,$(SABR_MRC_FILES),$(eval $(f)_CFLAGS += -fno-objc-arc))

include $(THEOS_MAKE_PATH)/tweak.mk

ifeq ($(SIMULATOR),1)
setup:: clean all
	@rm -f /opt/simject/$(TWEAK_NAME).dylib
	@cp -v $(THEOS_OBJ_DIR)/$(TWEAK_NAME).dylib /opt/simject/$(TWEAK_NAME).dylib
	@cp -v $(PWD)/$(TWEAK_NAME).plist /opt/simject/$(TWEAK_NAME).plist
endif
