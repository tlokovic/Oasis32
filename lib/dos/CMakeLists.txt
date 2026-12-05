# Oasis32 DOS Public ABI Interface Target (headers only)
add_library(oasis32_dos_abi INTERFACE)

target_include_directories(oasis32_dos_abi INTERFACE
    "${CMAKE_CURRENT_SOURCE_DIR}/include"
)

target_link_libraries(oasis32_dos_abi INTERFACE oasis32_abi)
