# Oasis32 DOS Public ABI Interface Target (headers only)
add_library(oasis32_dos_abi INTERFACE)

target_include_directories(oasis32_dos_abi INTERFACE
    "${CMAKE_CURRENT_SOURCE_DIR}/include"
)

target_link_libraries(oasis32_dos_abi INTERFACE oasis32_abi)

# Oasis32 DOS Cold-Tool Utility Library (strictly public ABI, --gc-sections friendly)
add_library(oasis32_dos_util STATIC
    src/dos_util.S
    src/dos_img_hdr.S
    src/dos_cmdq.S
    src/dos_argv_pack.S
)

target_compile_options(oasis32_dos_util PRIVATE ${OASIS32_ASM_FLAGS})

target_link_libraries(oasis32_dos_util PUBLIC
    oasis32_dos_abi
    oasis32_glob
    oasis32_oafs
    oasis32_path
    oasis32_strings
)

# Oasis32 DOS Testable File Tool Implementations (stateless, sink-aware, --gc-sections friendly)
add_library(oasis32_dos_tools STATIC
    src/tool_ls.S
    src/tool_rm.S
    src/tool_mkdir.S
    src/tool_rmdir.S
    src/tool_cat.S
    src/tool_touch.S
    src/tool_cp.S
    src/tool_mv.S
)

target_compile_options(oasis32_dos_tools PRIVATE ${OASIS32_ASM_FLAGS})

target_link_libraries(oasis32_dos_tools PUBLIC
    oasis32_dos_util
)
