oasis32_add_disk_executable(dos
    KERNEL_ONLY
    main.S
    console.S
    prompt.S
    ui.S
    disk.S
    cmd.S
    launch.S
    banner.S
)

set_source_files_properties(banner.S PROPERTIES
    OBJECT_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/banner.txt"
    COMPILE_OPTIONS "-Wa,-I${CMAKE_CURRENT_SOURCE_DIR}"
)

target_include_directories(dos PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}")
target_link_libraries(dos PRIVATE oasis32_oafs oasis32_oaxf oasis32_path oasis32_strings)

# Package resident kernel (LBA 0..127) + read-only OAFS recovery volume (LBA 128..65535)
oasis32_add_recovery_bundle(
    TARGET dos
    SUPER_LBA 128
    MAX_END_LBA 65536
    LABEL "DOS_RECOVERY"
    DIRS
        /dos
        /dos/helpfiles
        /dos/bin
    FILES
        "/dos/helpfiles/help.txt|${CMAKE_CURRENT_SOURCE_DIR}/helpfiles/help.txt"
        "/dos/bin/paint.boot|$<TARGET_FILE_DIR:paint_demo>/paint_demo.oa32_boot"
    DEPENDS
        paint_demo
)
