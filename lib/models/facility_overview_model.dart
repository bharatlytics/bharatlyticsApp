class FacilityOverviewModel {
  final String facilityId;
  final String facilityName;
  final String address;
  final int totalEmployeesPresent;
  final int activeVisitors;
  final int pendingVisitorApprovals;
  final int activeCctvAlerts;
  final int totalCamerasOnline;
  final int totalCameras;
  final double cameraHealthPct;
  final String plantStatus; // 'operational', 'warning', 'critical'

  FacilityOverviewModel({
    required this.facilityId,
    required this.facilityName,
    required this.address,
    required this.totalEmployeesPresent,
    required this.activeVisitors,
    required this.pendingVisitorApprovals,
    required this.activeCctvAlerts,
    required this.totalCamerasOnline,
    required this.totalCameras,
    required this.cameraHealthPct,
    required this.plantStatus,
  });

  factory FacilityOverviewModel.sample() {
    return FacilityOverviewModel(
      facilityId: 'plant_1',
      facilityName: 'Huber+Suhner — Main Plant 1',
      address: 'Plot 45, Sector 8, Industrial Estate',
      totalEmployeesPresent: 142,
      activeVisitors: 8,
      pendingVisitorApprovals: 2,
      activeCctvAlerts: 1,
      totalCamerasOnline: 18,
      totalCameras: 18,
      cameraHealthPct: 100.0,
      plantStatus: 'operational',
    );
  }
}
