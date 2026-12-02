allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}
// Beberapa plugin lama (mis. objectbox_flutter_libs 2.5.1, dependensi tidak langsung
// dari flutter_map_tile_caching) masih dikompilasi dengan android-31, sedangkan
// pustaka AndroidX terbaru butuh compileSdk >= 34 (cek AAR metadata gagal).
// Hook ini harus didaftarkan SEBELUM evaluationDependsOn(":app") agar berjalan
// sebelum afterEvaluate milik AGP pada setiap modul plugin.
val pluginCompileSdk = 36
subprojects {
    afterEvaluate {
        if (plugins.hasPlugin("com.android.library")) {
            val androidExtension = extensions.getByName("android")
                as com.android.build.gradle.LibraryExtension
            val current = androidExtension.compileSdk ?: 0
            if (current < pluginCompileSdk) {
                androidExtension.compileSdk = pluginCompileSdk
            }
        }
    }
}

subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
