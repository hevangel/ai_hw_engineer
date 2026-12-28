        {"keyboard", [&] { fresh(); test_keyboard(*b); }},
        {"udma", [&] { fresh(); test_udma(*b); }},
        {"usb", [&] { fresh(); test_usb(*b); }},
        {"ide_pio", [&] { fresh(); test_ide_pio(*b); }},
