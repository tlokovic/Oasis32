oasis32_add_disk_executable(dos
    KERNEL_ONLY
    main.S
    console.S
    prompt.S
    ui.S
    disk.S
    cmd.S
    launch.S
    syscall.S
    banner.S
)

set_source_files_properties(banner.S PROPERTIES
    OBJECT_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/banner.txt"
    COMPILE_OPTIONS "-Wa,-I${CMAKE_CURRENT_SOURCE_DIR}"
)

target_include_directories(dos PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}")
target_link_libraries(dos PRIVATE oasis32_dos_abi oasis32_oafs oasis32_oaxf oasis32_path oasis32_strings)

# Package resident kernel (LBA 0..127) + read-only OAFS install volume (LBA 128..65535)
oasis32_add_install_bundle(
    TARGET dos
    SUPER_LBA 128
    MAX_END_LBA 65536
    LABEL "DOS_INSTALL"
    DIRS
        /dos
        /dos/helpfiles
        /dos/bin
    FILES
        "/dos/helpfiles/help.txt|${CMAKE_CURRENT_SOURCE_DIR}/helpfiles/help.txt"
        "/dos/bin/paint|$<TARGET_FILE_DIR:paint>/paint.oa32_exe"
        "/dos/bin/paint.boot|$<TARGET_FILE_DIR:paint_demo>/paint_demo.oa32_boot"
    DEPENDS
        paint
        paint_demo
)
