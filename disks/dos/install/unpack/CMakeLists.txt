oasis32_add_dos_executable(_legacy_unpack
    unpack.S
)

target_link_libraries(_legacy_unpack-oasis32-exe PRIVATE
    _legacy_oasis32_dos_util
    _legacy_oasis32_pack
)

oasis32_add_midway_executable(unpack
    unpack.mw
)
