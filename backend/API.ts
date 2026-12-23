import { ipcRenderer, webUtils } from 'electron'
import Path from 'path'
import { pathToFileURL } from 'url'
import { v4 as uuid } from 'uuid'

export const channels = {
    toMain: {
        queryScenes: 'BuildSystem:query-available-scenes',
        queryPackages: 'BuildSystem:query-available-packages',
        createUnityProject: 'BuildSystem:create-unity-project',
        buildUnityProject: 'BuildSystem:build-unity-project',
        checkBuildSuccess: 'BuildSystem:check-build-success',
        openBuildDirectory: 'BuildSystem:open-build-directory',
        queryJsonScenes: 'BuildSystem:query-available-json-scenes',
        requestPreference: 'preferences:request',
        requestPreferences: 'preferences:request-all',
        changePreference: 'preferences:changed',
        requestProjectSetting: 'projectSettings:request',
        requestProjectSettings: 'projectSettings:request-all',
        changeProjectSetting: 'projectSettings:changed',
        unsafeSetProjectSetting: 'projectSettings:set-unsafe',
        changePackageSetting: 'unityPackageSettings:changed',
        setPackageSetting: 'unityPackageSettings:set',
        getPackageSetting: 'unityPackageSettings:get',
        setBuildSetting: 'buildSettings:set',
        getBuildSetting: 'buildSettings:get',
        createNewProject: 'project-manager:create-new-project',
        openArticyEditor: 'articy:open-editor',
        unloadProject: 'project-manager:unload-project',
        openProject: 'project-manager:open-project',
        openProjectFolder: 'project-manager:open-project-folder',
        openFloorMapEditor: 'BuildSystem:open-floor-map-editor',
        getPresentWorkingDirectory: 'project-manager:get-present-working-directory',
        showOpenFileDialog: 'util:show-open-file-dialog',
        floorMapNewPng: 'floor-map:new-png',
        floorMapNewSvg: 'floor-map:new-svg',
        floorMapGetSvg: 'floor-map:get-svg',
        floorMapLoadSvg: 'floor-map:load-svg',
        floorMapEditorConfirmClose: 'floor-map-editor:confirm-close',
        floorMapEditorCancelClose: 'floor-map-editor:cancel-close',
        getSceneObjects: 'scene:get-objects',
        shareProject: 'share:project',
        downloadProjectTemplates: 'share:download-projects',
        runPreprocessor: 'preprocessor:run',
        getSceneFileContents: 'project-manager:get-scene-file-contents',
        saveProject: 'project-manager:save-project',
        saveScene: 'scene-exporter:save-current-scene',
        downloadAvatar: 'avatar:download',
        deleteAvatarFromFileSystem: 'avatar:delete',
        exitApplication: 'main-window:exit-application',
        editorReady: 'main-window:editor-ready',
        detectSystemLanguage: 'localization:detect-system-language',
        getDefinitiveLanguage: 'localization:get-definitive-language',
        sendNewLanguageToAllWindows: 'localization:broadcast-language',
        adbGetDeviceConnected: 'adb:get-device-connected',
        adbInstallApk: 'adb:install-apk',
        checkPackageRegistryReachable: 'preferences:check-package-registry-reachable',
    },
    fromMain: {
        preferenceChangedFromBackendUnityPath: 'preferences:preference-changed-from-backend-unityPath',
        projectCreated: 'project-manager:project-created',
        projectOpened: 'project-manager:project-opened',
        projectUnloaded: 'project-manager:project-unloaded',
        spokeExportScene: 'spoke:export-scene',
        saveProjectInProgress: 'project-manager:save-project-in-progress',
        spokeSceneSavedSuccessfully: 'spoke:scene-saved-successfully',
        spokeProjectSavedSuccessfully: 'spoke:project-saved-successfully',
        spokePortTaken: 'spoke:portTaken',
        externalWindowOpened: 'articy:open-editor-and-disable-window',
        externalWindowClosed: 'articy:open-editor',
        tryExitApplication: 'editor:try-exit',
        floorMapEditorTryClose: 'floor-map-editor:try-close',
        newLanguage: 'localization:new-language',
        projectSettingChanged: 'projectSettings:changed-from-backend',
    },
}

class ValidChannels {
    toMain: string[]
    fromMain: string[]

    constructor() {
        this.toMain = Object.values(channels.toMain)
        this.fromMain = Object.values(channels.fromMain)
    }
}

/// From the renderer process to main. Resolves with the response from main. See ipcRenderer.invoke for more info.
const invoke = async (channel: string, ...args: any) => {
    const validChannels = new ValidChannels()
    if (validChannels.toMain.includes(channel)) {
        return ipcRenderer.invoke(channel, ...args)
    } else {
        console.error(`Invalid channel: ${channel}`)
    }
    return new Promise((_, reject) => {
        reject('Invalid channel')
    })
}

const listeners = new Map<string, any>()    // Map<uuid, function>

/// Used in the renderer process to receive messages from main. Returns an uuid that can be used to remove the listener.
/// See ipcRenderer.on for more info.
//@ts-ignore
const on = (channel: string, func) => {
    const validChannels = new ValidChannels()
    if (validChannels.fromMain.includes(channel)) {
        // Deliberately strip event as it includes `sender`
        const listener = (event, ...args) => func(...args)
        const id = uuid()
        ipcRenderer.on(channel, listener)
        listeners.set(id, listener)
        return id
    } else {
        console.error(`Invalid channel: ${channel}`)
    }
    return ''
}

/// Used in the renderer process to stop receiving messages from main.
/// Removes the specified listener from the listener array for the specified channel. See ipcRenderer.removeListener for more info.
const removeListener = (channel: string, funcId: string) => {
    const validChannels = new ValidChannels()
    if (validChannels.fromMain.includes(channel)) {
        ipcRenderer.removeListener(channel, listeners.get(funcId))
        listeners.delete(funcId)
    } else {
        console.error(`Invalid channel: ${channel}`)
    }
}

/// Returns the path of a file that was selected or dropped by the user. Replaces `File.path`, which Electron 32 removed.
const getPathForFile = (file: File) => webUtils.getPathForFile(file)

/// Converts a file system path to a URL that can be used in the renderer process.
const getFileUrl = (path: string) => pathToFileURL(path).toString()


export const API = {
    invoke: invoke,
    on: on,
    removeListener: removeListener,
    getPathForFile: getPathForFile,
    getFileUrl: getFileUrl,
    Path: Path,
    channels: channels,
}
