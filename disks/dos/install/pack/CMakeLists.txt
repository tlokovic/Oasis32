oasis32_add_dos_executable(_legacy_pack
    pack.S
)

target_link_libraries(_legacy_pack-oasis32-exe PRIVATE
    _legacy_oasis32_dos_util
    _legacy_oasis32_pack
)

oasis32_add_midway_executable(pack
    pack.mw
)
