This distribution was built under Ubuntu 22.04 with Qt 6.9.3, for 64-bit Intel/AMD processors.
It needs a Linux with glibc 2.34 or later (Ubuntu 22.04, Debian 12, Fedora 35 or more recent).

The Qt libraries are included: unpack the archive anywhere and run ./WP-34s (./HP-82240B for the printer
emulator). Nothing else needs to be installed, apart from the X11 libraries every desktop has. If it does
not start and reports a missing "xcb-cursor" library, install it with your distribution's package manager
(libxcb-cursor0 on Debian and Ubuntu, xcb-util-cursor on Fedora). Under Wayland it runs through XWayland.

Memory is saved in ~/.config/WP-34s.

Programs saved by the earlier versions of this emulator (2016) are converted automatically at first launch,
because some instruction codes changed in the firmware. The original files are kept, untouched, in
~/.config/WP-34s/Memory before renumbering.

The wp34s-logo.png icon is included if you want to add the emulator to your desktop's menus.
