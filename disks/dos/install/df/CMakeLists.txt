oasis32_add_dos_executable(df
    df.S
)

target_link_libraries(df-oasis32-exe PRIVATE
    oasis32_dos_util
)

oasis32_add_midway_executable(mw_df
    df.mw
)
