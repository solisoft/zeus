cmake_minimum_required(VERSION 3.21)
project(mural LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_AUTOMOC ON)
set(CMAKE_AUTORCC ON)
if(NOT CMAKE_BUILD_TYPE)
  set(CMAKE_BUILD_TYPE Release)
endif()

find_package(Qt6 REQUIRED COMPONENTS Core Gui Network Qml Quick QuickControls2 DBus Test)

# The pictures are made by a Zeus program, compiled to a library with a C header.
# Beside Zeus, the compiler that was built there is the one to use.
find_program(ZEUS zeus HINTS ${CMAKE_SOURCE_DIR}/../../target/release REQUIRED)
set(paint_library ${CMAKE_BINARY_DIR}/libmural-paint.so)
add_custom_command(
  OUTPUT ${paint_library} ${CMAKE_BINARY_DIR}/paint.h
  COMMAND ${ZEUS} build ${CMAKE_SOURCE_DIR}/src/paint.zs --lib -o ${paint_library}
  DEPENDS src/paint.zs
  VERBATIM)
add_custom_target(paint DEPENDS ${paint_library} ${CMAKE_BINARY_DIR}/paint.h)

# Everything but main.cpp, shared by the app and the tests, so each source
# compiles once and a new file in src/ needs no line here.
file(GLOB mural_sources CONFIGURE_DEPENDS src/*.cpp src/*.h)
list(REMOVE_ITEM mural_sources ${CMAKE_SOURCE_DIR}/src/main.cpp)
add_library(mural_core STATIC ${mural_sources})
target_include_directories(mural_core PUBLIC src)
target_link_libraries(mural_core PUBLIC
  Qt6::Core Qt6::Gui Qt6::Network Qt6::Qml Qt6::Quick Qt6::QuickControls2 Qt6::DBus
  ${paint_library})
target_include_directories(mural_core PRIVATE ${CMAKE_BINARY_DIR})
add_dependencies(mural_core paint)
target_compile_options(mural_core PUBLIC -Wall -Wextra)

add_executable(mural src/main.cpp src/resources.qrc)
target_link_libraries(mural PRIVATE mural_core)

# The tests load the real Main.qml, so they carry the resources too.
enable_testing()
add_executable(mural_tests tests/mural_tests.cpp src/resources.qrc)
target_link_libraries(mural_tests PRIVATE mural_core Qt6::Test)
add_test(NAME mural_tests COMMAND mural_tests)
add_test(NAME mural_cli COMMAND ${CMAKE_SOURCE_DIR}/tests/cli.sh $<TARGET_FILE:mural>)
# The program that paints has its own tests, in Zeus.
add_test(NAME paint_tests COMMAND ${ZEUS} test ${CMAKE_SOURCE_DIR}/src/paint.zs)
set_tests_properties(mural_tests mural_cli PROPERTIES ENVIRONMENT QT_QPA_PLATFORM=offscreen)

# `cmake --install build --prefix ~/.local` puts the app in the launcher
# before it is packaged; a package installs the same files under /usr.
include(GNUInstallDirs)
set_target_properties(mural PROPERTIES INSTALL_RPATH "$ORIGIN/../${CMAKE_INSTALL_LIBDIR}/mural")
install(TARGETS mural RUNTIME DESTINATION ${CMAKE_INSTALL_BINDIR})
install(FILES ${paint_library} DESTINATION ${CMAKE_INSTALL_LIBDIR}/mural)
install(FILES share/mural.desktop DESTINATION ${CMAKE_INSTALL_DATADIR}/applications)
install(FILES share/mural.svg DESTINATION ${CMAKE_INSTALL_DATADIR}/icons/hicolor/scalable/apps)
install(FILES LICENSE DESTINATION ${CMAKE_INSTALL_DATADIR}/licenses/mural)
