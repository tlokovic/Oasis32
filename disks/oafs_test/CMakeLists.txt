oasis32_add_disk_executable(oafs_test
    oafs_test.S
)

target_link_libraries(oafs_test PRIVATE oasis32_oafs)
