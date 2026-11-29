# ============================================================================
# 真灵动岛 (ZhenLingDongIsland)
# Dopamine rootless 越狱插件 / iOS 16.1.1 / iPhone 14 Pro Max (arm64e)
# ============================================================================

TARGET := iphone:clang:latest:15.0
INSTALL_TARGET_PROCESSES = SpringBoard

# Dopamine 为 rootless 布局，必须开启 rootless 打包方案
THEOS_PACKAGE_SCHEME = rootless

ARCHS = arm64 arm64e

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = ZhenLingDongIsland

ZhenLingDongIsland_FILES = Tweak.xm ZLDIslandAperture.mm
ZhenLingDongIsland_CFLAGS = -fobjc-arc -Wno-unused-parameter -Wno-deprecated-declarations
ZhenLingDongIsland_FRAMEWORKS = Foundation UIKit CoreGraphics QuartzCore

include $(THEOS_MAKE_PATH)/tweak.mk

# 把 Preferences 设置包随主插件一起编译
SUBPROJECTS += Preferences
include $(THEOS_MAKE_PATH)/aggregate.mk

after-install::
	install.exec "killall -9 SpringBoard"
