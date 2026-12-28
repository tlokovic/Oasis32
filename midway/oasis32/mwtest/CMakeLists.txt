# Native Oasis32 Midway Conformance Test Runner (`mwtest.oex`) and
# on-demand self-extracting installer (`mwtest_installer.oex`).
# Kept out of `/dos/` so it deploys to the user volume on demand.

if (NOT Python3_EXECUTABLE)
    find_package(Python3 COMPONENTS Interpreter REQUIRED)
endif()

oasis32_add_midway_executable(mwtest mwtest.mw)

# -----------------------------------------------------------------------------
# Self-Extracting DOS Installer (`mwtest_installer-oex`)
# Unpacks `/lib/midway/mwtest.oex` and `/lib/midway/tests/*.mwtest`.
# -----------------------------------------------------------------------------
file(GLOB MIDWAY_CONFORMANCE_TESTS CONFIGURE_DEPENDS
    "${CMAKE_CURRENT_LIST_DIR}/../../tests/*.mwtest"
)

set(_unpack_exe        "${CMAKE_BINARY_DIR}/dos/tools/unpack/unpack.oex")
set(_mwtest_stage_dir  "${CMAKE_CURRENT_BINARY_DIR}/mwtest_installer_stage")
set(_mwtest_pack_out   "${CMAKE_CURRENT_BINARY_DIR}/mwtest_files.opack")
set(_mwtest_sfx_out    "${CMAKE_CURRENT_BINARY_DIR}/mwtest_installer.oex")
set(_mwtest_stage_py   "${CMAKE_CURRENT_BINARY_DIR}/stage_mwtest_installer.py")

file(WRITE "${_mwtest_stage_py}"
"import os, shutil, sys\n"
"stage, mwtest_exe, tests_dir = sys.argv[1:4]\n"
"if os.path.exists(stage):\n"
"    shutil.rmtree(stage)\n"
"os.makedirs(os.path.join(stage, 'lib', 'midway', 'tests'), exist_ok=True)\n"
"shutil.copyfile(mwtest_exe, os.path.join(stage, 'lib', 'midway', 'mwtest.oex'))\n"
"for name in sorted(os.listdir(tests_dir)):\n"
"    if name.endswith('.mwtest'):\n"
"        with open(os.path.join(tests_dir, name), 'rb') as f:\n"
"            data = f.read().replace(b'\\r\\n', b'\\n')\n"
"        with open(os.path.join(stage, 'lib', 'midway', 'tests', name), 'wb') as f:\n"
"            f.write(data)\n"
)

add_custom_command(
    OUTPUT "${_mwtest_sfx_out}" "${_mwtest_pack_out}"
    COMMAND ${Python3_EXECUTABLE} "${_mwtest_stage_py}"
        "${_mwtest_stage_dir}"
        "${CMAKE_CURRENT_BINARY_DIR}/mwtest.oex"
        "${CMAKE_CURRENT_LIST_DIR}/../../tests"
    COMMAND ${Python3_EXECUTABLE} "${OASIS32_ROOT}/tools/oasis32_pack.py"
        -r "${_mwtest_stage_dir}" "${_mwtest_pack_out}"
    COMMAND ${Python3_EXECUTABLE} -c
        "import sys; open(sys.argv[3],'wb').write(open(sys.argv[1],'rb').read()+open(sys.argv[2],'rb').read())"
        "${_unpack_exe}" "${_mwtest_pack_out}" "${_mwtest_sfx_out}"
    DEPENDS
        mwtest-oex
        unpack-oex
        "${_mwtest_stage_py}"
        "${_unpack_exe}"
        "${OASIS32_ROOT}/tools/oasis32_pack.py"
        "${OASIS32_ROOT}/tools/pack_core.py"
        ${MIDWAY_CONFORMANCE_TESTS}
    COMMENT "Packing mwtest_files.opack and building self-extracting mwtest_installer.oex"
    VERBATIM
)

add_custom_target(mwtest_installer-oex ALL
    DEPENDS "${_mwtest_sfx_out}"
)
