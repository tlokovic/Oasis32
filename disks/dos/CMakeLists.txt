oasis32_add_disk_executable(dos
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
