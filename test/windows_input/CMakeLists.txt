cmake_minimum_required(VERSION 3.15)
project(dtv_windows_input_test LANGUAGES C)

add_executable(dtv_windows_input_test
  "../windows_input_guard_test.c"
  "../../windows/runner/windows_input_guard.c"
)
set_property(TARGET dtv_windows_input_test PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreaded")
target_compile_definitions(dtv_windows_input_test PRIVATE UNICODE _UNICODE WIN32_LEAN_AND_MEAN)
target_compile_options(dtv_windows_input_test PRIVATE /W4 /WX)
target_link_libraries(dtv_windows_input_test PRIVATE user32 dwmapi)
enable_testing()
add_test(NAME windows_input_guard COMMAND dtv_windows_input_test)
