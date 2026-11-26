TEMPLATE = app
TARGET = HP-82240B
DEPENDPATH += .
QT += network core5compat widgets dbus

macx {
  LIBS += -framework IOKit -framework CoreFoundation -framework Foundation
}
win32 {
  LIBS += -lsetupapi 
}


SOURCES = PrinterEmulatorMain.cpp PrinterEmulator.cpp PrintDataReader.cpp PaperWidget.cpp ScrollablePaper.cpp font82240b.cpp
HEADERS = PrinterEmulator.h PrintDataReader.h PaperWidget.h ScrollablePaper.h font82240b.h

win32 {
	RC_FILE = HP-82240B.rc
}

macx {
ICON = icons/HP-82240B.icns
QMAKE_MACOSX_DEPLOYMENT_TARGET = 12.0
QMAKE_APPLE_DEVICE_ARCHS = x86_64 arm64
QMAKE_CXXFLAGS += -Wno-error=implicit-function-declaration
CONFIG += sdk_no_version_check
}