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
)

target_include_directories(dos-oasis32-boot PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}")
target_link_libraries(dos-oasis32-boot PRIVATE oasis32_dos_abi oasis32_dos_util oasis32_oafs oasis32_path oasis32_strings)

add_subdirectory(install/cat)
add_subdirectory(install/cls)
add_subdirectory(install/cp)
add_subdirectory(install/df)
add_subdirectory(install/dl)
add_subdirectory(install/ed)
add_subdirectory(install/er)
add_subdirectory(install/font)
add_subdirectory(install/fontedit)
add_subdirectory(install/help)
add_subdirectory(install/ls)
add_subdirectory(install/mkdir)
add_subdirectory(install/mv)
add_subdirectory(install/pack)
add_subdirectory(install/page)
add_subdirectory(install/rm)
add_subdirectory(install/rmdir)
add_subdirectory(install/serialstat)
add_subdirectory(install/serialterm)
add_subdirectory(install/touch)
add_subdirectory(install/ul)
add_subdirectory(install/unpack)

# Audit on-system helpfiles (pure ASCII, <= 80 cols, zero dangling/orphan links)
find_package(Python3 COMPONENTS Interpreter REQUIRED)
file(GLOB DOS_HELPFILES CONFIGURE_DEPENDS "${OASIS32_ROOT}/docs/helpfiles/*.txt")
set(_helpfiles_audit_stamp "${CMAKE_CURRENT_BINARY_DIR}/helpfiles_audit.stamp")
add_custom_command(
    OUTPUT "${_helpfiles_audit_stamp}"
    COMMAND ${Python3_EXECUTABLE} "${OASIS32_ROOT}/cmake/audit_helpfiles.py"
        "${OASIS32_ROOT}/docs/helpfiles"
        --stamp "${_helpfiles_audit_stamp}"
    DEPENDS
        "${OASIS32_ROOT}/cmake/audit_helpfiles.py"
        ${DOS_HELPFILES}
    COMMENT "Auditing docs/helpfiles/*.txt (ASCII, <= 80 cols, links, reachability)"
    VERBATIM
)
add_custom_target(dos_audit_helpfiles DEPENDS "${_helpfiles_audit_stamp}")

# Shared install volume contents (used by both `dos` and `mw_dos` bundles)
set(_DOS_INSTALL_DIRS
    /bin
    /lib
    /tmp
    /dos
    /dos/assets
    /dos/helpfiles
    /dos/bin
)
set(_DOS_INSTALL_FILES
    "/dos/bin/cat|$<TARGET_FILE_DIR:cat-oasis32-exe>/cat.oasis32-exe"
    "/dos/bin/cls|$<TARGET_FILE_DIR:cls-oasis32-exe>/cls.oasis32-exe"
    "/dos/bin/cp|$<TARGET_FILE_DIR:cp-oasis32-exe>/cp.oasis32-exe"
    "/dos/bin/df|$<TARGET_FILE_DIR:df-oasis32-exe>/df.oasis32-exe"
    "/dos/bin/dl|$<TARGET_FILE_DIR:dl-oasis32-exe>/dl.oasis32-exe"
    "/dos/bin/ed|$<TARGET_FILE_DIR:ed-oasis32-exe>/ed.oasis32-exe"
    "/dos/bin/er|$<TARGET_FILE_DIR:er-oasis32-exe>/er.oasis32-exe"
    "/dos/bin/font|$<TARGET_FILE_DIR:font-oasis32-exe>/font.oasis32-exe"
    "/dos/bin/fontedit|$<TARGET_FILE_DIR:fontedit-oasis32-exe>/fontedit.oasis32-exe"
    "/dos/bin/help|$<TARGET_FILE_DIR:help-oasis32-exe>/help.oasis32-exe"
    "/dos/bin/ls|$<TARGET_FILE_DIR:ls-oasis32-exe>/ls.oasis32-exe"
    "/dos/bin/mkdir|$<TARGET_FILE_DIR:mkdir-oasis32-exe>/mkdir.oasis32-exe"
    "/dos/bin/mv|$<TARGET_FILE_DIR:mv-oasis32-exe>/mv.oasis32-exe"
    "/dos/bin/pack|$<TARGET_FILE_DIR:pack-oasis32-exe>/pack.oasis32-exe"
    "/dos/bin/page|$<TARGET_FILE_DIR:page-oasis32-exe>/page.oasis32-exe"
    "/dos/bin/rm|$<TARGET_FILE_DIR:rm-oasis32-exe>/rm.oasis32-exe"
    "/dos/bin/rmdir|$<TARGET_FILE_DIR:rmdir-oasis32-exe>/rmdir.oasis32-exe"
    "/dos/bin/serialstat|$<TARGET_FILE_DIR:serialstat-oasis32-exe>/serialstat.oasis32-exe"
    "/dos/bin/serialterm|$<TARGET_FILE_DIR:serialterm-oasis32-exe>/serialterm.oasis32-exe"
    "/dos/bin/touch|$<TARGET_FILE_DIR:touch-oasis32-exe>/touch.oasis32-exe"
    "/dos/bin/ul|$<TARGET_FILE_DIR:ul-oasis32-exe>/ul.oasis32-exe"
    "/dos/bin/unpack|$<TARGET_FILE_DIR:unpack-oasis32-exe>/unpack.oasis32-exe"
)
set(_DOS_INSTALL_TEXT_FILES
    "/dos/assets/banner.txt|${CMAKE_CURRENT_SOURCE_DIR}/install/assets/banner.txt"
)
set(_DOS_INSTALL_GLOB_TEXT_FILES
    "/dos/helpfiles|${OASIS32_ROOT}/docs/helpfiles/*.txt"
)
set(_DOS_INSTALL_DEPENDS
    dos_audit_helpfiles
    cat-oasis32-exe
    cls-oasis32-exe
    cp-oasis32-exe
    df-oasis32-exe
    dl-oasis32-exe
    ed-oasis32-exe
    er-oasis32-exe
    font-oasis32-exe
    fontedit-oasis32-exe
    help-oasis32-exe
    ls-oasis32-exe
    mkdir-oasis32-exe
    mv-oasis32-exe
    pack-oasis32-exe
    page-oasis32-exe
    rm-oasis32-exe
    rmdir-oasis32-exe
    serialstat-oasis32-exe
    serialterm-oasis32-exe
    touch-oasis32-exe
    ul-oasis32-exe
    unpack-oasis32-exe
)

# Package resident kernel (LBA 0..127) + read-only OAFS install volume (LBA 128..65535)
oasis32_add_install_bundle(
    TARGET dos
    SUPER_LBA 128
    MAX_END_LBA 65536
    LABEL "DOS_INSTALL"
    DIRS ${_DOS_INSTALL_DIRS}
    FILES ${_DOS_INSTALL_FILES}
    TEXT_FILES ${_DOS_INSTALL_TEXT_FILES}
    GLOB_TEXT_FILES ${_DOS_INSTALL_GLOB_TEXT_FILES}
    DEPENDS ${_DOS_INSTALL_DEPENDS}
)

# -----------------------------------------------------------------------------
# Parallel Midway DOS Kernel (`mw_dos-oasis32-boot` + `mw_dos_bundle`)
# -----------------------------------------------------------------------------
# `mw_dos` has its own install-volume manifest (omitting retired `page`): tools
# switch from legacy gas/ld builds to `mw_*` builds as each wave is ported.
if (OASIS32_HAS_MIDWAY)
    set(_MW_DOS_INSTALL_FILES
        "/dos/bin/cat|${CMAKE_CURRENT_BINARY_DIR}/install/cat/mw_cat.oasis32-exe"
        "/dos/bin/cls|${CMAKE_CURRENT_BINARY_DIR}/install/cls/mw_cls.oasis32-exe"
        "/dos/bin/cp|${CMAKE_CURRENT_BINARY_DIR}/install/cp/mw_cp.oasis32-exe"
        "/dos/bin/df|${CMAKE_CURRENT_BINARY_DIR}/install/df/mw_df.oasis32-exe"
        "/dos/bin/dl|${CMAKE_CURRENT_BINARY_DIR}/install/dl/mw_dl.oasis32-exe"
        "/dos/bin/ed|${CMAKE_CURRENT_BINARY_DIR}/install/ed/mw_ed.oasis32-exe"
        "/dos/bin/er|${CMAKE_CURRENT_BINARY_DIR}/install/er/mw_er.oasis32-exe"
        "/dos/bin/font|${CMAKE_CURRENT_BINARY_DIR}/install/font/mw_font.oasis32-exe"
        "/dos/bin/fontedit|${CMAKE_CURRENT_BINARY_DIR}/install/fontedit/mw_fontedit.oasis32-exe"
        "/dos/bin/help|${CMAKE_CURRENT_BINARY_DIR}/install/help/mw_help.oasis32-exe"
        "/dos/bin/ls|${CMAKE_CURRENT_BINARY_DIR}/install/ls/mw_ls.oasis32-exe"
        "/dos/bin/mkdir|${CMAKE_CURRENT_BINARY_DIR}/install/mkdir/mw_mkdir.oasis32-exe"
        "/dos/bin/mv|${CMAKE_CURRENT_BINARY_DIR}/install/mv/mw_mv.oasis32-exe"
        "/dos/bin/pack|${CMAKE_CURRENT_BINARY_DIR}/install/pack/mw_pack.oasis32-exe"
        "/dos/bin/rm|${CMAKE_CURRENT_BINARY_DIR}/install/rm/mw_rm.oasis32-exe"
        "/dos/bin/rmdir|${CMAKE_CURRENT_BINARY_DIR}/install/rmdir/mw_rmdir.oasis32-exe"
        "/dos/bin/serialstat|${CMAKE_CURRENT_BINARY_DIR}/install/serialstat/mw_serialstat.oasis32-exe"
        "/dos/bin/serialterm|${CMAKE_CURRENT_BINARY_DIR}/install/serialterm/mw_serialterm.oasis32-exe"
        "/dos/bin/touch|${CMAKE_CURRENT_BINARY_DIR}/install/touch/mw_touch.oasis32-exe"
        "/dos/bin/ul|${CMAKE_CURRENT_BINARY_DIR}/install/ul/mw_ul.oasis32-exe"
        "/dos/bin/unpack|${CMAKE_CURRENT_BINARY_DIR}/install/unpack/mw_unpack.oasis32-exe"
    )
    set(_MW_DOS_INSTALL_DEPENDS
        dos_audit_helpfiles
        mw_cat-oasis32-exe
        mw_cls-oasis32-exe
        mw_cp-oasis32-exe
        mw_df-oasis32-exe
        mw_dl-oasis32-exe
        mw_ed-oasis32-exe
        mw_er-oasis32-exe
        mw_font-oasis32-exe
        mw_fontedit-oasis32-exe
        mw_help-oasis32-exe
        mw_ls-oasis32-exe
        mw_mkdir-oasis32-exe
        mw_mv-oasis32-exe
        mw_pack-oasis32-exe
        mw_rm-oasis32-exe
        mw_rmdir-oasis32-exe
        mw_serialstat-oasis32-exe
        mw_serialterm-oasis32-exe
        mw_touch-oasis32-exe
        mw_ul-oasis32-exe
        mw_unpack-oasis32-exe
    )

    oasis32_add_midway_boot(mw_dos
        mw_dos.mw
        KERNEL_ONLY
        INCLUDE_DIRS "${CMAKE_CURRENT_SOURCE_DIR}"
    )

    oasis32_add_install_bundle(
        TARGET mw_dos
        SUPER_LBA 128
        MAX_END_LBA 65536
        LABEL "DOS_INSTALL"
        DIRS ${_DOS_INSTALL_DIRS}
        FILES ${_MW_DOS_INSTALL_FILES}
        TEXT_FILES ${_DOS_INSTALL_TEXT_FILES}
        GLOB_TEXT_FILES ${_DOS_INSTALL_GLOB_TEXT_FILES}
        DEPENDS ${_MW_DOS_INSTALL_DEPENDS}
    )
endif()
