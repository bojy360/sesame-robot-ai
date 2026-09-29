# MediaPipe (GestureChannel.kt) builds its graph from protobuf-lite messages,
# which look up fields such as `platform_` by name at runtime; R8 renaming
# them makes GestureRecognizer creation fail in release builds.
-keep class com.google.mediapipe.** { *; }
-keep class com.google.protobuf.** { *; }
-keepclassmembers class * extends com.google.protobuf.GeneratedMessageLite { *; }
# Flogger, used by MediaPipe's Graph, finds the logging class by walking the
# stack for its original class names.
-keep class com.google.common.flogger.** { *; }
-dontwarn com.google.mediapipe.**
-dontwarn com.google.common.flogger.**
-dontwarn com.google.protobuf.**
# OpenCV and ONNX Runtime (VisionChannel.kt) call back into Java classes by
# name from JNI.
-keep class org.opencv.** { *; }
-keep class ai.onnxruntime.** { *; }
