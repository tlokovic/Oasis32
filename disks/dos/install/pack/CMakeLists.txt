oasis32_add_dos_executable(pack
    pack.S
)

target_link_libraries(pack-oasis32-exe PRIVATE
    oasis32_dos_util
    oasis32_pack
)

oasis32_add_midway_executable(mw_pack
    pack.mw
)
