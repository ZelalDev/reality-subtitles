## Lip Reading (face and lip detection)

The home screen offers **Speech-to-Text** (the existing transcription screen) and **Lip Reading**. Lip Reading uses the rear camera and Apple Vision to outline the lips of the largest visible face in green. It does not predict words or include a lip-reading AI model.

Tap **Kamerayı Başlat** to request camera permission and begin the preview. **Durdur**, leaving the screen, or moving the app to the background stops capture and analysis. After a background transition or camera interruption, tap Start again. Denied permission shows an explanation and a Settings button.

Camera frames are processed only in memory. This feature has no photo/video file output, cache, database, or network upload. A serial background queue runs Vision at most eight times per second, discards late frames, and releases each frame's processing objects after analysis. Only lip coordinates, image dimensions, and the latest rendered 96×96 lip crop are sent to the UI. A small preview below the camera shows the crop live. Crops use a square region with a small margin, preserving proportions, and are rendered as sRGB RGBA8 images. A timestamped RAM buffer retains at most 16 frames and less than two seconds of samples, oldest first. Detection loss or camera stop clears the buffer and preview. Full camera frames are never retained in this buffer. No model inference is performed. The existing speech recording and transcription flow is separate.

Physical-device verification checklist:

- Grant camera permission, start the camera, and confirm the rear-camera preview.
- Move a face and lips in/out of view; check the green outline and both detection labels.
- Check that the 96×96 preview follows the same lips as the green outline, including near image edges.
- Hide the face and stop/restart repeatedly; confirm both the crop and outline clear and the camera indicator turns off when stopped.
- Leave the screen, lock the phone, or background the app during capture or the permission prompt; verify capture stops and does not automatically restart.
- Deny camera permission, then enable it in Settings and retry.
- Test a camera interruption and verify that restarting works.
- Open Speech-to-Text and transcribe with the available models.
- Profile memory and CPU on a real device during a prolonged session; confirm memory does not grow with captured frames.

