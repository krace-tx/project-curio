cmake_minimum_required(VERSION 3.20)
project(shield_cli LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

add_executable(shield-cli
    src/main.cpp
)

target_include_directories(shield-cli PRIVATE
    ${CMAKE_CURRENT_SOURCE_DIR}/src
    ${CMAKE_CURRENT_SOURCE_DIR}/../godot-module/shield
)

add_executable(shield-demo
    src/demo_inspector.cpp
)

target_include_directories(shield-demo PRIVATE
    ${CMAKE_CURRENT_SOURCE_DIR}/../godot-module/shield
)

add_executable(shield-verify
    src/verify_defenses.cpp
)

target_include_directories(shield-verify PRIVATE
    ${CMAKE_CURRENT_SOURCE_DIR}/src
    ${CMAKE_CURRENT_SOURCE_DIR}/../godot-module/shield
)

if(MSVC)
    target_compile_options(shield-cli PRIVATE /W4 /O2 /utf-8)
    target_link_libraries(shield-cli PRIVATE bcrypt)
    target_compile_options(shield-demo PRIVATE /W4 /O2 /utf-8)
    target_compile_options(shield-verify PRIVATE /W4 /O2 /utf-8)
    target_link_libraries(shield-verify PRIVATE bcrypt)
else()
    target_compile_options(shield-cli PRIVATE -Wall -Wextra -O2)
    target_compile_options(shield-demo PRIVATE -Wall -Wextra -O2)
    target_compile_options(shield-verify PRIVATE -Wall -Wextra -O2)
endif()
