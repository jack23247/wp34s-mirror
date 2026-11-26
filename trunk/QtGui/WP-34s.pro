TEMPLATE = app
TARGET = WP-34s
CONFIG += debug
DEPENDPATH += .
# QMAKE_PRE_LINK = $(MAKE) build_date
LIBS += $(OTHEROBJS) $(BASELIBS) $(SERIALLIB)
PRE_TARGETDEPS += $(BASELIBS)
INCLUDEPATH += $(SERIAL_INCLUDE) $(QTSERIAL_INCLUDE)

# Preserve debug symbols - don't strip
QMAKE_STRIP = echo
QMAKE_LFLAGS_DEBUG += -g

macx {
  LIBS += -framework IOKit -framework CoreFoundation -framework Foundation
}
win32 {
  LIBS += -lsetupapi
}

QT += xml network widgets core5compat dbus

SOURCES = QtGuiMain.cpp QtEmulator.cpp QtBackgroundImage.cpp QtKey.cpp QtKeyCode.cpp QtSkin.cpp QtScreenPainter.cpp \
	QtKeyboard.cpp QtSerialPort.cpp QtScreen.cpp QtCalculatorThread.cpp QtHeartBeatThread.cpp QtPreferencesDialog.cpp \
	QtNumberPaster.cpp QtDebugger.cpp QtRegistersModel.cpp QtIrPrint.cpp QtTextPainter.cpp QtNormalTextPainter.cpp \
	QtAccentedTextPainter.cpp QtSubscriptTextPainter.cpp QtSuperscriptTextPainter.cpp QtBoldTextPainter.cpp \
	QtPrinterSymbolTextPainter.cpp QtSpecialDigitPainter.cpp QtCatalogMenuItem.cpp QtCatalogMenu.cpp
	
HEADERS = QtEmulator.h QtBackgroundImage.h QtKey.h QtKeyCode.h QtSkin.h QtScreenPainter.h \
	QtKeyboard.h QtSerialPort.h QtScreen.h QtCalculatorThread.h QtHeartBeatThread.h QtPreferencesDialog.h \
	QtNumberPaster.h QtDebugger.h QtRegistersModel.h  QtTextPainter.h QtNormalTextPainter.h \
	QtAccentedTextPainter.h QtSubscriptTextPainter.h QtSuperscriptTextPainter.h QtBoldTextPainter.h \
	QtPrinterSymbolTextPainter.h QtSpecialDigitPainter.h QtCatalogMenuItem.h QtCatalogMenu.h

win32 {
	RC_FILE = WP-34s.rc
}

macx {
ICON = icons/wp34s-logo.icns
QMAKE_MACOSX_DEPLOYMENT_TARGET = 12.0
QMAKE_APPLE_DEVICE_ARCHS = x86_64 arm64
# Qt 6.9's qyieldcpu.h calls the arm64 __yield() builtin, which recent clang
# reports as an implicitly-declared library function (error by default).
QMAKE_CXXFLAGS += -Wno-error=implicit-function-declaration
CONFIG += sdk_no_version_check
}
