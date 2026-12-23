oasis32_add_dos_executable(unpack
    unpack.S
)

target_link_libraries(unpack-oasis32-exe PRIVATE
    oasis32_dos_util
    oasis32_pack
)

oasis32_add_midway_executable(mw_unpack
    unpack.mw
)
