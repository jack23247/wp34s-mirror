TEMPLATE = lib
CONFIG += staticlib
TARGET = qtserial
DEPENDPATH += .
INCLUDEPATH += $(SERIAL_INCLUDE)

SOURCES = QtSerialPortHelper.cpp
HEADERS = QtSerialPortHelper.h

macx {
QMAKE_MACOSX_DEPLOYMENT_TARGET = 12.0
QMAKE_APPLE_DEVICE_ARCHS = x86_64 arm64
QMAKE_CXXFLAGS += -Wno-error=implicit-function-declaration
CONFIG += sdk_no_version_check
}
