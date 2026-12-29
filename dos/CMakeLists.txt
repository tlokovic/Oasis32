# =============================================================================
# Oasis32 DOS Kernel, Tools & Install Bundle (`dos/`)
# =============================================================================

# DOS tools (`dos/tools/*`)
add_subdirectory(tools/cat)
add_subdirectory(tools/cls)
add_subdirectory(tools/cp)
add_subdirectory(tools/df)
add_subdirectory(tools/dl)
add_subdirectory(tools/ed)
add_subdirectory(tools/er)
add_subdirectory(tools/font)
add_subdirectory(tools/fontedit)
add_subdirectory(tools/help)
add_subdirectory(tools/ls)
add_subdirectory(tools/mkdir)
add_subdirectory(tools/mv)
add_subdirectory(tools/pack)
add_subdirectory(tools/rm)
add_subdirectory(tools/rmdir)
add_subdirectory(tools/serialstat)
add_subdirectory(tools/serialterm)
add_subdirectory(tools/touch)
add_subdirectory(tools/ul)
add_subdirectory(tools/unpack)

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

# -----------------------------------------------------------------------------
# DOS Kernel & Install Bundle (`dos_kernel_only-obt` + `dos_bundle-obt`)
# -----------------------------------------------------------------------------
set(_DOS_INSTALL_DEPENDS
    dos_audit_helpfiles
    cat-oex
    cls-oex
    cp-oex
    df-oex
    dl-oex
    ed-oex
    er-oex
    font-oex
    fontedit-oex
    help-oex
    ls-oex
    mkdir-oex
    mv-oex
    mwa-oex
    mwc-oex
    pack-oex
    rm-oex
    rmdir-oex
    serialstat-oex
    serialterm-oex
    touch-oex
    ul-oex
    unpack-oex
)

oasis32_add_midway_boot(dos
    private/dos_main.mw
    KERNEL_ONLY
)

set(_mkdos_script "${OASIS32_ROOT}/tools/oasis_cli/mkdos.py")
set(_dos_manifest "${CMAKE_CURRENT_SOURCE_DIR}/dos.manifest")
set(_dos_kernel_obt "${CMAKE_CURRENT_BINARY_DIR}/dos_kernel.obt")
set(_dos_bundle_obt "${CMAKE_CURRENT_BINARY_DIR}/dos.obt")
file(GLOB_RECURSE _DOS_LIB_MW_FILES CONFIGURE_DEPENDS "${OASIS32_ROOT}/lib/*.mw")

set(_DOS_INSTALL_FILES
    "${_dos_kernel_obt}"
    "${CMAKE_BINARY_DIR}/dos/tools/cat/cat.oex"
    "${CMAKE_BINARY_DIR}/dos/tools/cls/cls.oex"
    "${CMAKE_BINARY_DIR}/dos/tools/cp/cp.oex"
    "${CMAKE_BINARY_DIR}/dos/tools/df/df.oex"
    "${CMAKE_BINARY_DIR}/dos/tools/dl/dl.oex"
    "${CMAKE_BINARY_DIR}/dos/tools/ed/ed.oex"
    "${CMAKE_BINARY_DIR}/dos/tools/er/er.oex"
    "${CMAKE_BINARY_DIR}/dos/tools/font/font.oex"
    "${CMAKE_BINARY_DIR}/dos/tools/fontedit/fontedit.oex"
    "${CMAKE_BINARY_DIR}/dos/tools/help/help.oex"
    "${CMAKE_BINARY_DIR}/dos/tools/ls/ls.oex"
    "${CMAKE_BINARY_DIR}/dos/tools/mkdir/mkdir.oex"
    "${CMAKE_BINARY_DIR}/dos/tools/mv/mv.oex"
    "${CMAKE_BINARY_DIR}/midway/oasis32/mwa/mwa.oex"
    "${CMAKE_BINARY_DIR}/midway/oasis32/mwc/mwc.oex"
    "${CMAKE_BINARY_DIR}/dos/tools/pack/pack.oex"
    "${CMAKE_BINARY_DIR}/dos/tools/rm/rm.oex"
    "${CMAKE_BINARY_DIR}/dos/tools/rmdir/rmdir.oex"
    "${CMAKE_BINARY_DIR}/dos/tools/serialstat/serialstat.oex"
    "${CMAKE_BINARY_DIR}/dos/tools/serialterm/serialterm.oex"
    "${CMAKE_BINARY_DIR}/dos/tools/touch/touch.oex"
    "${CMAKE_BINARY_DIR}/dos/tools/ul/ul.oex"
    "${CMAKE_BINARY_DIR}/dos/tools/unpack/unpack.oex"
)

add_custom_command(
    OUTPUT "${_dos_bundle_obt}"
    COMMAND ${Python3_EXECUTABLE} "${_mkdos_script}"
        "${_dos_manifest}"
        --kernel "${_dos_kernel_obt}"
        --output "${_dos_bundle_obt}"
    DEPENDS
        dos_kernel_only-obt
        "${_mkdos_script}"
        "${_dos_manifest}"
        "${CMAKE_CURRENT_SOURCE_DIR}/private/banner.txt"
        "${OASIS32_ROOT}/midway/errors.txt"
        "${OASIS32_ROOT}/midway/oasis32/helpfiles/midway-oasis32.txt"
        ${DOS_HELPFILES}
        ${_DOS_LIB_MW_FILES}
        ${_DOS_INSTALL_FILES}
        ${_DOS_INSTALL_DEPENDS}
    COMMENT "Packing dos.obt via mkdos.py (dos/dos.manifest)"
    VERBATIM
)

add_custom_target(dos_bundle-obt ALL
    DEPENDS "${_dos_bundle_obt}"
)
