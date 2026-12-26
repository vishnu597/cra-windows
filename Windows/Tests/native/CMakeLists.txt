# Checks of the Win32 helpers that need no CEF and no XAML (Windows/scripts/test-native.ps1).
cmake_minimum_required(VERSION 3.20)
project(CraNativeTests CXX)
set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
add_executable(CraNativeTests main.cpp ../../Sources/CraCEFWin/CraWindowFill.cpp ../../Sources/CraCEFWin/CraWindowEdge.cpp ../../Sources/CraCEFWin/CraMenu.cpp ../../Sources/CraCEFWin/CraPageCover.cpp)
target_include_directories(CraNativeTests PRIVATE ../../Sources/CraCEFWin/include)
target_compile_definitions(CraNativeTests PRIVATE UNICODE _UNICODE NOMINMAX WIN32_LEAN_AND_MEAN)
target_link_libraries(CraNativeTests PRIVATE user32 gdi32 advapi32 userenv)
