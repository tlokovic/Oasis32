oasis32_add_disk_executable(dos
    main.S
    console.S
    prompt.S
    ui.S
    disk.S
    cmd.S
    launch.S
)

target_include_directories(dos PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}")
target_link_libraries(dos PRIVATE oasis32_oafs oasis32_oaxf oasis32_path oasis32_strings)
