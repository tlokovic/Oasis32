oasis32_add_disk_executable(dos
    KERNEL_ONLY
    LINKER_SCRIPT "${CMAKE_CURRENT_SOURCE_DIR}/dos.ld.S"
    LD_INCLUDE_DIRS
        "${CMAKE_CURRENT_SOURCE_DIR}"
        "${OASIS32_ROOT}/lib/dos/include"
    SOURCES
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

add_subdirectory(install/font)
add_subdirectory(install/fontedit)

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
        "/dos/bin/font|$<TARGET_FILE_DIR:font>/font.oa32_exe"
        "/dos/bin/fontedit|$<TARGET_FILE_DIR:fontedit>/fontedit.oa32_exe"
    DEPENDS
        font
        fontedit
)
