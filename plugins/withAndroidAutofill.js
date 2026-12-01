const {
  withAndroidManifest,
  withDangerousMod,
  withAndroidStyles,
  withAppBuildGradle,
} = require('@expo/config-plugins');
const fs = require('fs');
const path = require('path');

const withAndroidAutofill = (config) => {
  // 1. Inject androidx.biometric dependency into app/build.gradle
  config = withAppBuildGradle(config, (config) => {
    if (!config.modResults.contents.includes('androidx.biometric:biometric')) {
      config.modResults.contents = config.modResults.contents.replace(
        /dependencies\s*\{/,
        'dependencies {\n    implementation("androidx.biometric:biometric:1.2.0-alpha05")'
      );
    }
    return config;
  });

  // 2. Copy files in dangerous mod during prebuild
  config = withDangerousMod(config, [
    'android',
    async (config) => {
      const projectRoot = config.modRequest.projectRoot;
      const pluginAndroidDir = path.join(projectRoot, 'plugins', 'android');
      const targetJavaDir = path.join(
        projectRoot,
        'android',
        'app',
        'src',
        'main',
        'java',
        'com',
        'sombooosteam',
        'fuin'
      );
      const targetResDir = path.join(projectRoot, 'android', 'app', 'src', 'main', 'res');

      if (fs.existsSync(pluginAndroidDir)) {
        // Copy Java/Kotlin files
        const srcJava = path.join(pluginAndroidDir, 'java');
        if (fs.existsSync(srcJava) && fs.existsSync(targetJavaDir)) {
          fs.readdirSync(srcJava).forEach((f) => {
            fs.copyFileSync(path.join(srcJava, f), path.join(targetJavaDir, f));
          });
        }

        // Copy Layouts
        const srcLayout = path.join(pluginAndroidDir, 'res', 'layout');
        const targetLayout = path.join(targetResDir, 'layout');
        if (fs.existsSync(srcLayout)) {
          fs.mkdirSync(targetLayout, { recursive: true });
          fs.readdirSync(srcLayout).forEach((f) => {
            fs.copyFileSync(path.join(srcLayout, f), path.join(targetLayout, f));
          });
        }

        // Copy XML configs
        const srcXml = path.join(pluginAndroidDir, 'res', 'xml');
        const targetXml = path.join(targetResDir, 'xml');
        if (fs.existsSync(srcXml)) {
          fs.mkdirSync(targetXml, { recursive: true });
          fs.readdirSync(srcXml).forEach((f) => {
            fs.copyFileSync(path.join(srcXml, f), path.join(targetXml, f));
          });
        }

        // Copy Drawables
        const srcDrawable = path.join(pluginAndroidDir, 'res', 'drawable');
        const targetDrawable = path.join(targetResDir, 'drawable');
        if (fs.existsSync(srcDrawable)) {
          fs.mkdirSync(targetDrawable, { recursive: true });
          fs.readdirSync(srcDrawable).forEach((f) => {
            fs.copyFileSync(path.join(srcDrawable, f), path.join(targetDrawable, f));
          });
        }

        // Copy Values
        const srcValues = path.join(pluginAndroidDir, 'res', 'values');
        const targetValues = path.join(targetResDir, 'values');
        if (fs.existsSync(srcValues)) {
          fs.mkdirSync(targetValues, { recursive: true });
          fs.readdirSync(srcValues).forEach((f) => {
            const targetF = path.join(targetValues, f);
            if (!fs.existsSync(targetF)) {
              fs.copyFileSync(path.join(srcValues, f), targetF);
            }
          });
        }

        // Ensure MainApplication registers FuinAutofillPackage
        const mainAppFile = path.join(targetJavaDir, 'MainApplication.kt');
        if (fs.existsSync(mainAppFile)) {
          let mainAppContent = fs.readFileSync(mainAppFile, 'utf8');
          if (!mainAppContent.includes('FuinAutofillPackage()')) {
            mainAppContent = mainAppContent.replace(
              /PackageList\(this\)\.packages\.apply\s*\{/,
              'PackageList(this).packages.apply {\n          add(FuinAutofillPackage())'
            );
            fs.writeFileSync(mainAppFile, mainAppContent, 'utf8');
          }
        }

        // Ensure MainActivity enforces FLAG_SECURE synchronously in onCreate (MOB-NV-02)
        const mainActivityFile = path.join(targetJavaDir, 'MainActivity.kt');
        if (fs.existsSync(mainActivityFile)) {
          let mainActContent = fs.readFileSync(mainActivityFile, 'utf8');
          let modified = false;
          if (!mainActContent.includes('import android.view.WindowManager')) {
            mainActContent = mainActContent.replace(
              /import android\.os\.Bundle/,
              'import android.os.Bundle\nimport android.view.WindowManager'
            );
            modified = true;
          }
          if (!mainActContent.includes('WindowManager.LayoutParams.FLAG_SECURE')) {
            mainActContent = mainActContent.replace(
              /super\.onCreate\([^\n]*\)/,
              '$&\n    window.setFlags(\n      WindowManager.LayoutParams.FLAG_SECURE,\n      WindowManager.LayoutParams.FLAG_SECURE\n    )'
            );
            modified = true;
          }
          if (modified) {
            fs.writeFileSync(mainActivityFile, mainActContent, 'utf8');
          }
        }
      }
      return config;
    },
  ]);

  // 3. Inject Theme.AutofillDialog into styles.xml
  config = withAndroidStyles(config, (config) => {
    try {
      if (!config.modResults.resources) {
        config.modResults.resources = {};
      }
      const styles = config.modResults.resources.style || [];
      const hasAutofillDialog = styles.some((s) => s.$ && s.$.name === 'Theme.AutofillDialog');
      if (!hasAutofillDialog) {
        styles.push({
          $: {
            name: 'Theme.AutofillDialog',
            parent: 'Theme.AppCompat.DayNight.Dialog',
          },
          item: [
            { $: { name: 'android:windowBackground' }, _: '@android:color/transparent' },
            { $: { name: 'android:windowNoTitle' }, _: 'true' },
            { $: { name: 'android:windowIsFloating' }, _: 'true' },
            { $: { name: 'android:windowElevation' }, _: '8dp' },
          ],
        });
        config.modResults.resources.style = styles;
      }
    } catch (e) {
      console.warn('[withAndroidAutofill] Failed to inject styles:', e);
    }
    return config;
  });

  // 4. Android Manifest registration
  return withAndroidManifest(config, (config) => {
    const manifestRoot = config.modResults.manifest;

    // Ensure REQUEST_INSTALL_PACKAGES permission for verified in-app APK updates
    manifestRoot['uses-permission'] = manifestRoot['uses-permission'] || [];
    const hasInstallPerm = manifestRoot['uses-permission'].some(
      (p) => p.$ && p.$['android:name'] === 'android.permission.REQUEST_INSTALL_PACKAGES'
    );
    if (!hasInstallPerm) {
      manifestRoot['uses-permission'].push({
        $: { 'android:name': 'android.permission.REQUEST_INSTALL_PACKAGES' },
      });
    }

    // Ensure Android 11+ package visibility for APK signing-certificate verification on launchable apps
    manifestRoot.queries = manifestRoot.queries || [{ intent: [] }];
    const firstQueries = manifestRoot.queries[0];
    firstQueries.intent = firstQueries.intent || [];
    const hasLauncherQuery = firstQueries.intent.some(
      (i) =>
        Array.isArray(i.action) &&
        i.action.some((a) => a.$ && a.$['android:name'] === 'android.intent.action.MAIN')
    );
    if (!hasLauncherQuery) {
      firstQueries.intent.push({
        action: [{ $: { 'android:name': 'android.intent.action.MAIN' } }],
        category: [{ $: { 'android:name': 'android.intent.category.LAUNCHER' } }],
      });
    }

    const mainApplication = manifestRoot.application[0];
    mainApplication.$ = mainApplication.$ || {};
    // Enforce Zero-Cloud invariant: never back up SharedPreferences or app data to Android Auto Backup (MOB-08)
    mainApplication.$['android:allowBackup'] = 'false';

    // Ensure service is declared
    mainApplication.service = mainApplication.service || [];
    const hasService = mainApplication.service.some(
      (s) => s.$['android:name'] === '.FuinAutofillService'
    );

    if (!hasService) {
      mainApplication.service.push({
        $: {
          'android:name': '.FuinAutofillService',
          'android:label': 'Fuin',
          'android:permission': 'android.permission.BIND_AUTOFILL_SERVICE',
          'android:exported': 'true',
        },
        'intent-filter': [
          {
            action: [
              {
                $: {
                  'android:name': 'android.service.autofill.AutofillService',
                },
              },
            ],
          },
        ],
        'meta-data': [
          {
            $: {
              'android:name': 'android.autofill',
              'android:resource': '@xml/autofill_service_config',
            },
          },
        ],
      });
    }

    // Ensure auth activity is declared (using Theme.AppCompat.DayNight.Dialog which is guaranteed to exist)
    mainApplication.activity = mainApplication.activity || [];
    const hasAuthActivity = mainApplication.activity.some(
      (a) => a.$['android:name'] === '.AutofillAuthActivity'
    );

    if (!hasAuthActivity) {
      mainApplication.activity.push({
        $: {
          'android:name': '.AutofillAuthActivity',
          'android:theme': '@style/Theme.AppCompat.DayNight.Dialog',
          'android:exported': 'false',
          'android:excludeFromRecents': 'true',
          'android:taskAffinity': '',
          'android:launchMode': 'standard',
        },
      });
    } else {
      const authAct = mainApplication.activity.find((a) => a.$['android:name'] === '.AutofillAuthActivity');
      if (authAct && authAct.$) {
        authAct.$['android:theme'] = '@style/Theme.AppCompat.DayNight.Dialog';
        authAct.$['android:taskAffinity'] = '';
        authAct.$['android:launchMode'] = 'standard';
      }
    }

    // Ensure dedicated FuinUpdateFileProvider is declared for scoped cacheDir/fuin_updates APK installation
    mainApplication.provider = mainApplication.provider || [];
    const hasUpdateProvider = mainApplication.provider.some(
      (p) => p.$ && p.$['android:name'] === '.FuinUpdateFileProvider'
    );
    if (!hasUpdateProvider) {
      mainApplication.provider.push({
        $: {
          'android:name': '.FuinUpdateFileProvider',
          'android:authorities': '${applicationId}.apkupdateprovider',
          'android:exported': 'false',
          'android:grantUriPermissions': 'true',
        },
        'meta-data': [
          {
            $: {
              'android:name': 'android.support.FILE_PROVIDER_PATHS',
              'android:resource': '@xml/fuin_update_paths',
            },
          },
        ],
      });
    }

    // Ensure non-exported ClipboardClearReceiver is declared for OS-level clipboard auto-clear alarms
    mainApplication.receiver = mainApplication.receiver || [];
    const hasClipboardClearReceiver = mainApplication.receiver.some(
      (r) => r.$ && r.$['android:name'] === '.ClipboardClearReceiver'
    );
    if (!hasClipboardClearReceiver) {
      mainApplication.receiver.push({
        $: {
          'android:name': '.ClipboardClearReceiver',
          'android:exported': 'false',
        },
      });
    } else {
      const clipReceiver = mainApplication.receiver.find(
        (r) => r.$ && r.$['android:name'] === '.ClipboardClearReceiver'
      );
      if (clipReceiver && clipReceiver.$) {
        clipReceiver.$['android:exported'] = 'false';
      }
    }

    // Strip unnecessary sensitive permissions injected by Expo/RN dependencies via tools:node="remove"
    manifestRoot.$ = manifestRoot.$ || {};
    manifestRoot.$['xmlns:tools'] = 'http://schemas.android.com/tools';
    const BLOCKED_PERMISSIONS = [
      'android.permission.RECORD_AUDIO',
      'android.permission.SYSTEM_ALERT_WINDOW',
      'android.permission.READ_EXTERNAL_STORAGE',
      'android.permission.WRITE_EXTERNAL_STORAGE',
      'android.permission.READ_MEDIA_IMAGES',
    ];
    manifestRoot['uses-permission'] = manifestRoot['uses-permission'].filter(
      (p) => !p?.$?.['android:name'] || !BLOCKED_PERMISSIONS.includes(p.$['android:name'])
    );
    for (const permName of BLOCKED_PERMISSIONS) {
      manifestRoot['uses-permission'].push({
        $: {
          'android:name': permName,
          'tools:node': 'remove',
        },
      });
    }

    return config;
  });
};

module.exports = withAndroidAutofill;
