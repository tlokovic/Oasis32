oasis32_add_disk_executable(dos
    main.S
    console.S
    prompt.S
    ui.S
)

target_include_directories(dos PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}")
