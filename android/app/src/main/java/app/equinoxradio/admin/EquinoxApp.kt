package app.equinoxradio.admin

import android.app.Application
import android.content.Context
import app.equinoxradio.admin.monitor.StreamMonitor
import app.equinoxradio.admin.net.AdminAccess
import app.equinoxradio.admin.net.CountryLookup
import app.equinoxradio.admin.net.OpsBridgeClient
import app.equinoxradio.admin.net.SecureStore
import app.equinoxradio.admin.net.SubWaveClient
import app.equinoxradio.admin.ui.debug.DebugModel
import app.equinoxradio.admin.ui.live.LiveModel
import app.equinoxradio.admin.ui.producer.JingleCueModel
import app.equinoxradio.admin.ui.producer.ProducerModel
import app.equinoxradio.admin.ui.setup.SetupFlow
import app.equinoxradio.admin.ui.stats.StatsModel
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob

/** The app's long-lived objects, created once at launch (iOS `AppServices`). */
class EquinoxApp : Application() {
    lateinit var services: AppServices
        private set

    override fun onCreate() {
        super.onCreate()
        services = AppServices(this)
    }
}

class AppServices(context: Context) {
    val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    val settings = AppSettings(context)
    val secure = SecureStore(context)
    val access = AdminAccess(context.getSharedPreferences("access", Context.MODE_PRIVATE), secure, scope)
    val client = SubWaveClient(settings, access)
    val bridge = OpsBridgeClient(settings, secure)
    val lock = AppLock()
    val setup = SetupFlow(settings)
    val live = LiveModel(client, settings, access)
    val producer = ProducerModel(client)
    val jingles = JingleCueModel(client)
    val stats = StatsModel(client, access)
    val debug = DebugModel(client, bridge, settings, access, app.equinoxradio.admin.ui.debug.ActionLog(context.getSharedPreferences("actions", Context.MODE_PRIVATE)))
    val countries = CountryLookup(bridge)
    val monitor = StreamMonitor(context, client, settings, scope)
}

val Context.services: AppServices get() = (applicationContext as EquinoxApp).services
