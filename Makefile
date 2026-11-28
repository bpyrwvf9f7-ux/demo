# ============================================================================
# 真灵动岛 (ZhenLingDongIsland)
# Dopamine rootless 越狱插件 / iOS 16.1.1 / iPhone 14 Pro Max (arm64e)
# ============================================================================

TARGET := iphone:clang:16.5:15.0
INSTALL_TARGET_PROCESSES = SpringBoard

# Dopamine 为 rootless 布局，必须开启 rootless 打包方案
THEOS_PACKAGE_SCHEME = rootless

ARCHS = arm64 arm64e

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = ZhenLingDongIsland

ZhenLingDongIsland_FILES = Tweak.xm
ZhenLingDongIsland_CFLAGS = -fobjc-arc -Wno-unused-parameter
ZhenLingDongIsland_FRAMEWORKS = Foundation UIKit CoreGraphics BulletinBoard
ZhenLingDongIsland_PRIVATE_FRAMEWORKS = BulletinBoard

# 包信息
PACKAGE_NAME = com.zhenlingdongisland
PACKAGE_VERSION = 1.0.0
PACKAGE_AUTHOR = zldisland
PACKAGE_DESCRIPTION = "在系统设置中选择应用，将其通知投递到原生灵动岛展示"
PACKAGE_LICENSE = GPL-3.0
PACKAGE_DEPENDS = "mobilesubstrate | ellekit, preferenceloader"

include $(THEOS_MAKE_PATH)/tweak.mk

# 把 Preferences 设置包随主插件一起编译
SUBPROJECTS += Preferences
include $(THEOS_MAKE_PATH)/aggregate.mk

after-install::
	install.exec "killall -9 SpringBoard"
