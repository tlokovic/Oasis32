# Oasis32 Standalone Bootable Images (`boot_images/`)
# All targets under boot_images/ link strictly against the public ABI (`oasis32_abi`).

add_subdirectory(hello_world)
add_subdirectory(churn_vram)
add_subdirectory(video_disable)
add_subdirectory(hardware_demo)
add_subdirectory(paint_demo)
add_subdirectory(drawrand)
add_subdirectory(test_suite)
