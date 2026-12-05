# AGP 9 的严格 R8 规则需要显式保留反射调用的无参构造函数。
# Room/WorkManager 由插件间接引入，在 Flutter 界面创建前初始化。
-keep class * extends androidx.room.RoomDatabase {
    public <init>();
}

-keep class * extends androidx.work.InputMerger {
    public <init>();
}

# 诊断通过反射读取现有实例，不创建额外相机或推理器。
-keepclassmembers class com.ultralytics.yolo.YOLOView {
    androidx.camera.core.ImageAnalysis imageAnalysisUseCase;
    androidx.camera.core.Camera camera;
    com.ultralytics.yolo.Predictor predictor;
}
-keepclassmembers class com.ultralytics.yolo.BasePredictor {
    com.ultralytics.yolo.InferenceModel rtModel;
}
