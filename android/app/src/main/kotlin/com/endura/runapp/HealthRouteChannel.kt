package com.endura.runapp

import android.content.Intent
import android.os.Build
import androidx.activity.result.ActivityResultLauncher
import androidx.health.connect.client.HealthConnectClient
import androidx.health.connect.client.PermissionController
import androidx.health.connect.client.contracts.ExerciseRouteRequestContract
import androidx.health.connect.client.records.DistanceRecord
import androidx.health.connect.client.records.ExerciseRoute
import androidx.health.connect.client.records.ExerciseRouteResult
import androidx.health.connect.client.records.ExerciseSessionRecord
import androidx.health.connect.client.records.StepsRecord
import androidx.health.connect.client.records.metadata.Metadata
import androidx.health.connect.client.request.ReadRecordsRequest
import androidx.health.connect.client.time.TimeRangeFilter
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import java.time.Instant

/**
 * Reads the GPS route (and the session's own distance) of a Health Connect
 * exercise session written by another app — e.g. a Garmin run synced by
 * Garmin Connect. The `health` plugin lists sessions but can't read routes.
 *
 * Route access: with the blanket READ_EXERCISE_ROUTES permission granted (newer
 * Health Connect builds), routes come back directly. Otherwise Health Connect
 * reports ConsentRequired, and — only when Dart asks with allowPrompt — the
 * per-session consent screen is shown.
 *
 * Every call degrades to "no route" rather than throwing to Dart, so an
 * import never fails just because the map is missing.
 */
class HealthRouteChannel(private val activity: FlutterFragmentActivity) {

    companion object {
        const val CHANNEL = "endura/health_routes"

        // Raw string: connect-client 1.1.0-rc03 has no constant for it yet.
        const val READ_EXERCISE_ROUTES = "android.permission.health.READ_EXERCISE_ROUTES"
    }

    private val scope = MainScope()
    private var pendingPermission: CompletableDeferred<Set<String>>? = null
    private var pendingRoute: CompletableDeferred<ExerciseRoute?>? = null

    // Registered at construction (inside onCreate), before the activity starts.
    private val permissionLauncher: ActivityResultLauncher<Set<String>> =
        activity.registerForActivityResult(
            PermissionController.createRequestPermissionResultContract()
        ) { granted ->
            pendingPermission?.complete(granted)
            pendingPermission = null
        }

    private val routeLauncher: ActivityResultLauncher<String> =
        activity.registerForActivityResult(ExerciseRouteRequestContract()) { route ->
            pendingRoute?.complete(route)
            pendingRoute = null
        }

    fun register(messenger: BinaryMessenger) {
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "requestRouteAccess" -> scope.launch {
                    result.success(requestRouteAccess())
                }
                "readSession" -> scope.launch {
                    result.success(readSession(call))
                }
                "listRunSessions" -> scope.launch {
                    // An error, not an empty list: "no runs" and "couldn't
                    // read" must look different on the import screen.
                    try {
                        result.success(listRunSessions(call))
                    } catch (e: Exception) {
                        result.error("read_failed", e.message, null)
                    }
                }
                "status" -> scope.launch {
                    result.success(status())
                }
                "openSettings" -> result.success(openSettings())
                else -> result.notImplemented()
            }
        }
    }

    fun dispose() = scope.cancel()

    private fun client(): HealthConnectClient? =
        if (HealthConnectClient.getSdkStatus(activity) == HealthConnectClient.SDK_AVAILABLE) {
            HealthConnectClient.getOrCreate(activity)
        } else {
            null
        }

    /**
     * {sdk: available|update_required|unavailable, granted: [permission]}.
     * What the import screen shows, so it never claims access it doesn't have.
     */
    private suspend fun status(): Map<String, Any?> {
        val sdk = when (HealthConnectClient.getSdkStatus(activity)) {
            HealthConnectClient.SDK_AVAILABLE -> "available"
            HealthConnectClient.SDK_UNAVAILABLE_PROVIDER_UPDATE_REQUIRED -> "update_required"
            else -> "unavailable"
        }
        val granted = if (sdk == "available") {
            try {
                HealthConnectClient.getOrCreate(activity)
                    .permissionController.getGrantedPermissions().toList()
            } catch (e: Exception) {
                emptyList()
            }
        } else {
            emptyList()
        }
        return mapOf("sdk" to sdk, "granted" to granted)
    }

    /**
     * Opens Endura's page in Health Connect (Android 14+), else the Health
     * Connect app. After two denials Android stops showing the consent
     * dialog, so this is the only way back. False when neither opens.
     */
    private fun openSettings(): Boolean {
        val intents = buildList {
            if (Build.VERSION.SDK_INT >= 34) {
                add(
                    Intent("android.health.connect.action.MANAGE_HEALTH_PERMISSIONS")
                        .putExtra(Intent.EXTRA_PACKAGE_NAME, activity.packageName)
                )
            }
            add(Intent(HealthConnectClient.ACTION_HEALTH_CONNECT_SETTINGS))
        }
        for (intent in intents) {
            try {
                activity.startActivity(intent)
                return true
            } catch (e: Exception) {
                // Try the next one.
            }
        }
        return false
    }

    /** True when the blanket route permission is (now) granted. */
    private suspend fun requestRouteAccess(): Boolean {
        val client = client() ?: return false
        return try {
            val granted = client.permissionController.getGrantedPermissions()
            if (READ_EXERCISE_ROUTES in granted) return true
            val deferred = CompletableDeferred<Set<String>>()
            pendingPermission = deferred
            permissionLauncher.launch(setOf(READ_EXERCISE_ROUTES))
            READ_EXERCISE_ROUTES in deferred.await()
        } catch (e: Exception) {
            false
        }
    }

    /**
     * {routeStatus: data|consent_required|none|unavailable,
     *  route: [{t: epochMs, lat, lng, alt?}], distanceM?}
     */
    private suspend fun readSession(call: MethodCall): Map<String, Any?> {
        val id = call.argument<String>("id")
        val allowPrompt = call.argument<Boolean>("allowPrompt") ?: false
        val client = client()
        if (id == null || client == null) return mapOf("routeStatus" to "unavailable")

        return try {
            val session = client.readRecord(ExerciseSessionRecord::class, id).record
            val distanceM = sessionDistance(client, session)

            var status: String
            var route: ExerciseRoute? = null
            when (val r = session.exerciseRouteResult) {
                is ExerciseRouteResult.Data -> {
                    status = "data"
                    route = r.exerciseRoute
                }
                is ExerciseRouteResult.ConsentRequired -> {
                    status = "consent_required"
                    if (allowPrompt) {
                        val deferred = CompletableDeferred<ExerciseRoute?>()
                        pendingRoute = deferred
                        routeLauncher.launch(id)
                        route = deferred.await()
                        if (route != null) status = "data"
                    }
                }
                else -> status = "none"
            }

            mapOf(
                "routeStatus" to status,
                "distanceM" to distanceM,
                "route" to (route?.route ?: emptyList()).map { loc ->
                    mapOf(
                        "t" to loc.time.toEpochMilli(),
                        "lat" to loc.latitude,
                        "lng" to loc.longitude,
                        "alt" to loc.altitude?.inMeters,
                    )
                },
            )
        } catch (e: Exception) {
            mapOf("routeStatus" to "unavailable")
        }
    }

    /**
     * Running sessions (outdoor + treadmill) in [startMs, endMs]:
     * [{id, start, end, source, manual, distanceM?, steps?}]. Throws when
     * Health Connect refuses the read (e.g. Exercise access off).
     *
     * Replaces the `health` plugin's WORKOUT read, which also reads
     * TotalCaloriesBurnedRecord for every session and fails outright without
     * that permission. Play's Health Connect review rejects permissions the
     * app doesn't surface, and calories shown in-app are estimated, so the
     * session is read here with distance + steps only.
     */
    private suspend fun listRunSessions(call: MethodCall): List<Map<String, Any?>> {
        val startMs = call.argument<Number>("startMs")?.toLong()
        val endMs = call.argument<Number>("endMs")?.toLong()
        val client = client()
        if (startMs == null || endMs == null || client == null) return emptyList()

        val sessions = client.readRecords(
            ReadRecordsRequest(
                recordType = ExerciseSessionRecord::class,
                timeRangeFilter = TimeRangeFilter.between(
                    Instant.ofEpochMilli(startMs),
                    Instant.ofEpochMilli(endMs),
                ),
            )
        ).records.filter {
            it.exerciseType == ExerciseSessionRecord.EXERCISE_TYPE_RUNNING ||
                it.exerciseType == ExerciseSessionRecord.EXERCISE_TYPE_RUNNING_TREADMILL
        }
        return sessions.map { s ->
            mapOf(
                "id" to s.metadata.id,
                "start" to s.startTime.toEpochMilli(),
                "end" to s.endTime.toEpochMilli(),
                "source" to s.metadata.dataOrigin.packageName,
                "manual" to (s.metadata.recordingMethod ==
                    Metadata.RECORDING_METHOD_MANUAL_ENTRY),
                "distanceM" to sessionDistance(client, s),
                "steps" to sessionSteps(client, s),
            )
        }
    }

    /** Steps over the session window, preferring the session app's own. */
    private suspend fun sessionSteps(
        client: HealthConnectClient,
        session: ExerciseSessionRecord,
    ): Long? {
        return try {
            val records = client.readRecords(
                ReadRecordsRequest(
                    recordType = StepsRecord::class,
                    timeRangeFilter = TimeRangeFilter.between(session.startTime, session.endTime),
                )
            ).records
            val origin = session.metadata.dataOrigin.packageName
            val own = records.filter { it.metadata.dataOrigin.packageName == origin }
            val total = (own.ifEmpty { records }).sumOf { it.count }
            if (total == 0L) null else total
        } catch (e: Exception) {
            null
        }
    }

    /**
     * Distance recorded by the same app as the session, over its window. The
     * plugin sums every app's DistanceRecords, which double-counts when the
     * phone also logged steps-based distance during the run.
     */
    private suspend fun sessionDistance(
        client: HealthConnectClient,
        session: ExerciseSessionRecord,
    ): Double? {
        return try {
            val origin = session.metadata.dataOrigin.packageName
            val records = client.readRecords(
                ReadRecordsRequest(
                    recordType = DistanceRecord::class,
                    timeRangeFilter = TimeRangeFilter.between(session.startTime, session.endTime),
                )
            ).records.filter { it.metadata.dataOrigin.packageName == origin }
            if (records.isEmpty()) null else records.sumOf { it.distance.inMeters }
        } catch (e: Exception) {
            null
        }
    }
}
