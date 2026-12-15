package com.pedguedes.panellingo

import android.app.Application
import com.pedguedes.panellingo.di.AppContainer

/** Wires the container once per process; there is no framework DI to learn here. */
class PanellingoApplication : Application() {
    lateinit var container: AppContainer
        private set

    override fun onCreate() {
        super.onCreate()
        container = AppContainer(this)
    }
}
