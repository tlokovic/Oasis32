# =============================================================================
# Oasis32 Midway Core (.mw) CMake Build & Serial Deploy Helpers
# =============================================================================
# Auto-discovers the sibling `../midway` repository (override via -DMIDWAY_DIR).
# When `midway/python/mw_core.py` is present, provides:
#   - oasis32_add_midway_executable(<base_name> <entry.mw> [DEPENDS ...])
#       -> targets `<base_name>-oasis32-exe` and `send_<base_name>-oasis32-exe`
#   - oasis32_add_midway_boot(<base_name> <entry.mw> [DEPENDS ...])
#       -> targets `<base_name>-oasis32-boot` and `send_<base_name>-oasis32-boot`
# When `midway` is absent, both helpers are graceful no-ops so gas/ld builds
# continue working unchanged.
# =============================================================================

include_guard(GLOBAL)

set(MIDWAY_DIR "${OASIS32_ROOT}/../midway" CACHE PATH
    "Path to the sibling midway repository")
get_filename_component(MIDWAY_DIR "${MIDWAY_DIR}" ABSOLUTE)

set(_OASIS32_MW_CORE "${MIDWAY_DIR}/python/mw_core.py")
if (EXISTS "${_OASIS32_MW_CORE}")
    set(OASIS32_HAS_MIDWAY TRUE)
    if (NOT Python3_EXECUTABLE)
        find_package(Python3 COMPONENTS Interpreter REQUIRED)
    endif()
else()
    set(OASIS32_HAS_MIDWAY FALSE)
endif()

set(_OASIS32_MW_ABI_FILES
    "${OASIS32_ROOT}/include/midway/bios.mw"
    "${OASIS32_ROOT}/include/midway/dos.mw"
    "${OASIS32_ROOT}/include/midway/oa32.mw"
    "${OASIS32_ROOT}/include/midway/oaex.mw"
)

function(_oasis32_add_midway_image BASE_NAME EXT ENTRY_MW)
    if (NOT OASIS32_HAS_MIDWAY)
        return()
    endif()

    cmake_parse_arguments(MW "" "" "DEPENDS" ${ARGN})

    get_filename_component(_entry_abs "${ENTRY_MW}" ABSOLUTE
        BASE_DIR "${CMAKE_CURRENT_SOURCE_DIR}")
    set(_img_name "${BASE_NAME}.${EXT}")
    set(_out_img "${CMAKE_CURRENT_BINARY_DIR}/${_img_name}")
    set(_target_name "${BASE_NAME}-${EXT}")
    set(_send_script "${OASIS32_ROOT}/tools/oaxf_send.py")

    set(_extra_deps "")
    foreach(_d IN LISTS MW_DEPENDS)
        get_filename_component(_d_abs "${_d}" ABSOLUTE
            BASE_DIR "${CMAKE_CURRENT_SOURCE_DIR}")
        list(APPEND _extra_deps "${_d_abs}")
    endforeach()

    add_custom_command(
        OUTPUT "${_out_img}"
        COMMAND ${Python3_EXECUTABLE} "${_OASIS32_MW_CORE}"
            -I "${OASIS32_ROOT}/include/midway"
            -I "${OASIS32_ROOT}/lib"
            --out-dir "${CMAKE_CURRENT_BINARY_DIR}"
            "${_entry_abs}"
        DEPENDS
            "${_entry_abs}"
            "${_OASIS32_MW_CORE}"
            ${_OASIS32_MW_ABI_FILES}
            ${_extra_deps}
        COMMENT "Assembling ${_img_name} with Midway Core"
        VERBATIM
    )

    add_custom_target(${_target_name} ALL
        DEPENDS "${_out_img}"
    )

    add_custom_target(send_${_target_name}
        DEPENDS ${_target_name}
        COMMAND ${Python3_EXECUTABLE} "${_send_script}" "${_out_img}"
        COMMENT "Sending ${_img_name} to Oasis32 over serial"
        USES_TERMINAL
        VERBATIM
    )
endfunction()

function(oasis32_add_midway_executable BASE_NAME ENTRY_MW)
    _oasis32_add_midway_image("${BASE_NAME}" "oasis32-exe" "${ENTRY_MW}" ${ARGN})
endfunction()

function(oasis32_add_midway_boot BASE_NAME ENTRY_MW)
    _oasis32_add_midway_image("${BASE_NAME}" "oasis32-boot" "${ENTRY_MW}" ${ARGN})
endfunction()
