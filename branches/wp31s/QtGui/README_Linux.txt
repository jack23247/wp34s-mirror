This distribution was built under Ubuntu 22.04 with Qt 6.9.3, for 64-bit Intel/AMD processors.
It needs a Linux with glibc 2.34 or later (Ubuntu 22.04, Debian 12, Fedora 35 or more recent).

The Qt libraries are included: unpack the archive anywhere and run ./WP-31s. Nothing else needs to be
installed, apart from the X11 libraries every desktop has. If it does not start and reports a missing
"xcb-cursor" library, install it with your distribution's package manager (libxcb-cursor0 on Debian and
Ubuntu, xcb-util-cursor on Fedora). Under Wayland it runs through XWayland.

Memory is saved in ~/.config/WP-31s.

The wp31s-logo.png icon is included if you want to add the emulator to your desktop's menus.
