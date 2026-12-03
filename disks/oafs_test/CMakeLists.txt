oasis32_add_disk_executable(oafs_test
    oafs_test.S
    path_test.S
    strings_test.S
)

target_link_libraries(oafs_test PRIVATE oasis32_oafs oasis32_path oasis32_strings)
