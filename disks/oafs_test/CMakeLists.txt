oasis32_add_disk_executable(oafs_test
    oafs_test.S
    path_test.S
    strings_test.S
    "${CMAKE_SOURCE_DIR}/lib/font/src/font_test.S"
)

target_link_libraries(oafs_test-oasis32-boot PRIVATE oasis32_oafs oasis32_path oasis32_strings oasis32_font)
