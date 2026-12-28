// minimize_bridge — makes an app's own minimize button reach the Lua config.
//
// Hyprland 0.57 parses a client's minimize request (xdg_toplevel.set_minimized,
// X11 WM_CHANGE_STATE) and then drops it in CWindow::onUpdateState. Only a
// taskbar's request (wlr-foreign-toplevel) raises the `window.minimize` event.
// This plugin raises the same event for the client's request; what minimizing
// means is decided in app_switcher.lua.
//
// It only listens to public signals: no function hooks, no Hyprland state.
// Built by build-minimize-bridge.sh, loaded by minimize_bridge.lua. Delete all
// three if Hyprland starts emitting window.minimize from onUpdateState itself.

#include <hyprland/src/desktop/state/WindowState.hpp>
#include <hyprland/src/desktop/view/window/Window.hpp>
#include <hyprland/src/desktop/view/window/WindowBackend.hpp>
#include <hyprland/src/event/EventBus.hpp>
#include <hyprland/src/plugins/PluginAPI.hpp>

#include <stdexcept>
#include <string_view>
#include <vector>

namespace {
    struct SWatchedWindow {
        PHLWINDOWREF        window;
        CHyprSignalListener stateRequest;
    };

    // Dropping a listener unregisters it, so clearing these on exit leaves
    // nothing in Hyprland pointing at unloaded code.
    std::vector<SWatchedWindow> watched;
    CHyprSignalListener         windowCreated;

    void watch(const PHLWINDOW& window) {
        std::erase_if(watched, [](const auto& entry) { return entry.window.expired(); });

        const PHLWINDOWREF ref = window;
        watched.push_back({
            .window       = ref,
            .stateRequest = window->backend().m_events.stateRequest.listen([ref](const Desktop::View::SBackendStateRequest& request) {
                const auto WINDOW = ref.lock();
                if (WINDOW && WINDOW->mapped() && request.minimized.has_value())
                    Event::bus()->m_events.window.minimize.emit(WINDOW, *request.minimized);
            }),
        });
    }
}

APICALL EXPORT std::string PLUGIN_API_VERSION() {
    return HYPRLAND_API_VERSION;
}

APICALL EXPORT PLUGIN_DESCRIPTION_INFO PLUGIN_INIT(HANDLE) {
    // Hyprland's C++ ABI changes between builds; running against the wrong one
    // would crash the session.
    if (std::string_view{__hyprland_api_get_hash()} != __hyprland_api_get_client_hash())
        throw std::runtime_error("built for a different Hyprland");

    windowCreated = Event::bus()->m_events.window.create.listen([](PHLWINDOW window) { watch(window); });
    for (const auto& window : Desktop::windowState()->windows())
        watch(window);

    return {"minimize_bridge", "Emits window.minimize for client minimize requests", "chezmoi", "1.0"};
}

APICALL EXPORT void PLUGIN_EXIT() {
    windowCreated.reset();
    watched.clear();
}
