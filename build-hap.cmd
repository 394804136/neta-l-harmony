@echo off
rem 本机命令行构建（不签名）—— 双击即可，产物在 entry\build\default\outputs\default\
setlocal
set NODE_HOME=C:\tools\node
set JAVA_HOME=C:\Program Files\Microsoft\jdk-17.0.20.101-hotspot
set DEVECO_SDK_HOME=E:\ohos-sdk\sdkroot
set OHOS_BASE_SDK_HOME=E:\ohos-sdk\sdkroot
set NODE_PATH=%~dp0hvigor\hvigor-node-modules\node_modules
set PATH=%NODE_HOME%;%JAVA_HOME%\bin;%PATH%

echo [1/2] 编译 ArkTS 并打包 HAP ...
"%NODE_HOME%\node.exe" "%~dp0hvigor\hvigor-node-modules\node_modules\@ohos\hvigor\bin\hvigor.js" --mode module -p product=default -p buildMode=debug assembleHap --no-daemon %*
if errorlevel 1 (
  echo.
  echo 构建失败，日志见 .hvigor\outputs\build-logs\
  exit /b 1
)

echo.
echo [2/2] 产物：
dir /b "%~dp0entry\build\default\outputs\default\*.hap"
endlocal
