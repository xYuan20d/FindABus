package com.github.amapkit.map.overlays.marker

import android.animation.ValueAnimator
import android.location.Location
import android.view.animation.LinearInterpolator
import com.amap.api.maps.AMap
import com.amap.api.maps.model.BitmapDescriptor
import com.amap.api.maps.model.LatLng
import com.amap.api.maps.model.Marker
import java.lang.ref.WeakReference

class MarkerController(marker: Marker, consumeTapEvents: Boolean) : MarkerOptionsSink {

    private val weakMarker = WeakReference(marker)
    val id: String = marker.id
    var consumeTapEvents = consumeTapEvents
        private set

    val isInfoWindowShown: Boolean
        get() = weakMarker.get()?.isInfoWindowShown ?: false

    private var motion: ValueAnimator? = null
    private var lastReport: LatLng? = null

    fun stopMotion() {
        motion?.cancel()
        motion = null
    }

    fun remove() {
        stopMotion()
        weakMarker.get()?.remove()
    }

    // Animate only a confirmed displacement of the same vehicle. A repeated
    // report must not restart the animation, or push it beyond the last fix.
    fun moveVehicle(to: LatLng) {
        if (lastReport == to) return
        lastReport = to
        stopMotion()
        val marker = weakMarker.get() ?: return
        val from = marker.position ?: return
        val distance = FloatArray(1)
        Location.distanceBetween(from.latitude, from.longitude, to.latitude, to.longitude, distance)
        if (distance[0] < 2 || distance[0] > 400) {
            marker.position = to
            return
        }
        motion = ValueAnimator.ofFloat(0f, 1f).apply {
            duration = 2600L
            interpolator = LinearInterpolator()
            addUpdateListener {
                val t = it.animatedFraction
                marker.position = LatLng(from.latitude + (to.latitude - from.latitude) * t,
                    from.longitude + (to.longitude - from.longitude) * t)
            }
            start()
        }
    }

    override fun setAlpha(alpha: Float) {
        val marker = weakMarker.get() ?: return
        marker.alpha = alpha
    }

    override fun setAnchor(u: Float, v: Float) {
        val marker = weakMarker.get() ?: return
        marker.setAnchor(u, v)
    }

    override fun setDraggable(draggable: Boolean) {
        val marker = weakMarker.get() ?: return
        marker.isDraggable = draggable
    }

    override fun setFlat(flat: Boolean) {
        val marker = weakMarker.get() ?: return
        marker.isFlat = flat
    }

    override fun setIcon(bitmapDescriptor: BitmapDescriptor?) {
        val marker = weakMarker.get() ?: return
        marker.setIcon(bitmapDescriptor)
    }

    override fun setTitle(title: String?) {
        val marker = weakMarker.get() ?: return
        marker.title = title
    }

    override fun setSnippet(snippet: String?) {
        val marker = weakMarker.get() ?: return
        marker.snippet = snippet
    }

    override fun setPosition(position: LatLng?) {
        val marker = weakMarker.get() ?: return
        marker.position = position
    }

    override fun setRotation(rotation: Float) {
        val marker = weakMarker.get() ?: return
        marker.rotateAngle = rotation
    }

    override fun setVisible(visible: Boolean) {
        val marker = weakMarker.get() ?: return
        marker.isVisible = visible
    }

    override fun setZIndex(zIndex: Float) {
        val marker = weakMarker.get() ?: return
        marker.zIndex = zIndex
    }

    override fun setInfoWindowEnable(enable: Boolean) {
        val marker = weakMarker.get() ?: return
        marker.isInfoWindowEnable = enable
    }

    override fun setClickable(clickable: Boolean) {
        val marker = weakMarker.get() ?: return
        marker.isClickable = clickable
    }

    override fun setConsumeTapEvents(consumeTapEvents: Boolean) {
        this.consumeTapEvents = consumeTapEvents
    }

    fun showInfoWindow() {
        val marker = weakMarker.get() ?: return
        marker.showInfoWindow()
    }

    fun hideInfoWindow() {
        val marker = weakMarker.get() ?: return
        marker.hideInfoWindow()
    }

}
