package com.gamepad.remote.di

import android.content.Context
import com.gamepad.remote.discovery.HostDiscoveryManager
import com.gamepad.remote.security.LicenseStore
import com.gamepad.remote.security.TrustedHostStore
import dagger.Module
import dagger.Provides
import dagger.hilt.InstallIn
import dagger.hilt.android.qualifiers.ApplicationContext
import dagger.hilt.components.SingletonComponent
import javax.inject.Singleton

@Module
@InstallIn(SingletonComponent::class)
object AppModule {
    @Provides
    @Singleton
    fun provideAppContext(@ApplicationContext context: Context): Context = context

    @Provides
    @Singleton
    fun provideHostDiscoveryManager(@ApplicationContext context: Context): HostDiscoveryManager =
        HostDiscoveryManager(context)

    @Provides
    @Singleton
    fun provideTrustedHostStore(@ApplicationContext context: Context): TrustedHostStore =
        TrustedHostStore(context)

    @Provides
    @Singleton
    fun provideLicenseStore(@ApplicationContext context: Context): LicenseStore =
        LicenseStore(context)
}
