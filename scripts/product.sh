# 제품 이름. build-app.sh · release.sh가 이 파일을 읽는다(source).
# install.sh는 혼자 내려받아 실행되므로 같은 값을 그 파일 맨 위에 따로 둔다.
# 이름을 바꿀 때 함께 고칠 곳: 이 파일, install.sh 맨 위(지금 이름은 LEGACY에 더한다),
# AppIdentity(sweeply-core/Sources/SweeplyCore/JunkScanner.swift, 지금 이름은 legacy에 더한다), Package.swift의 제품 이름.

PRODUCT_NAME="Sweeply"                       # 보이는 이름. 앱 번들(Sweeply.app) · 앱 실행 파일 · 릴리스 zip 이름
PRODUCT_SLUG="sweeply"                       # 소문자 이름. MCP 도우미(sweeply-mcp) · 저장소 이름
GITHUB_OWNER="chonghg22"
GITHUB_REPO="$GITHUB_OWNER/$PRODUCT_SLUG"
BUNDLE_ID="io.github.$GITHUB_OWNER.$PRODUCT_SLUG"

APP_NAME="$PRODUCT_NAME"                     # 앱 번들 이름(.app 빼고)
EXECUTABLE="$PRODUCT_NAME"                   # Package.swift의 앱 실행 파일 제품 이름
HELPER="$PRODUCT_SLUG-mcp"                   # Package.swift의 MCP 서버 제품 이름
ASSET="$PRODUCT_NAME.zip"                    # 릴리스 파일 이름(install.sh가 받는 이름)
