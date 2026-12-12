# 검색엔진 등록

공개 주소: https://memorizeme-app.netlify.app/

## 배포 설정

기존 UI 변경 없이 공개 페이지 7개의 canonical과 sitemap.xml, robots.txt를 생성한다.
관리자·제작용 페이지는 기존 noindex를 유지하고 사이트맵에서 제외한다.
소유 확인 값은 비밀번호가 아닌 공개 HTML 메타태그의 content 값이다.

Netlify의 Builds 환경 변수:

| 변수 | 값 |
| --- | --- |
| NEXT_PUBLIC_SITE_URL | https://memorizeme-app.netlify.app |
| GOOGLE_SITE_VERIFICATION | Google에서 발급한 태그의 content 값 |
| NAVER_SITE_VERIFICATION | 네이버에서 발급한 태그의 content 값 |

값을 저장한 뒤 코드를 Push해 재배포한다. 발급하지 않은 확인 값은 비워 둔다.
각 서비스에서 소유 확인을 마친 뒤에도 메타태그는 유지한다.

## Google

1. https://search.google.com/search-console/ 에서 속성 추가 → URL 접두어.
2. HTML 파일 방식으로 발급받은 googled54b2709f92cad6c.html을 public에 원본 그대로 추가했다. 이 방식에서는 GOOGLE_SITE_VERIFICATION 환경 변수 입력이 필요 없다.
3. 코드를 Push해 배포하고 https://memorizeme-app.netlify.app/googled54b2709f92cad6c.html 에서 확인 문자열이 표시되는지 확인한 뒤 소유권 확인을 누른다. 인증 이후에도 파일은 유지한다.
4. Sitemaps에 sitemap.xml을 제출한다.
5. URL 검사에 공개 주소를 입력하고 색인 생성 요청을 누른다.

## 네이버

1. https://searchadvisor.naver.com/ 에서 웹마스터 도구 → 사이트 등록.
2. HTML 파일 방식으로 발급받은 naver91d31f0a45ac7db04bd1d7354a2d1ace.html을 public에 원본 그대로 추가했다. 이 방식에서는 NAVER_SITE_VERIFICATION 환경 변수 입력이 필요 없다.
3. 코드를 Push해 배포하고 https://memorizeme-app.netlify.app/naver91d31f0a45ac7db04bd1d7354a2d1ace.html 에서 확인 문자열이 표시되는지 확인한 뒤 소유 확인을 누른다. 인증 이후에도 파일은 유지한다.
4. 요청 → 사이트맵 제출에 https://memorizeme-app.netlify.app/sitemap.xml 을 입력한다.
5. 요청 → 웹 페이지 수집에서 홈페이지 수집을 요청한다.

## 다음

https://register.search.daum.net/ 의 신규등록 → 사이트검색에서 신청한다.

- URL: https://memorizeme-app.netlify.app/
- 제목 제안: Memorize Me 메모라이즈 미
- 설명 제안: Google 시트와 CSV·XLSX 단어장을 활용하는 플래시카드, 퀴즈, 맞춤 복습 학습 앱입니다.
- 분류: 신청 화면에 제공되는 교육·영어 학습 관련 분류 중 가장 가까운 항목.
- 신청자와 결과 수신 이메일: 운영자가 직접 입력.

## 배포 후 확인

- /robots.txt 와 /sitemap.xml 이 200으로 응답하는지 확인.
- 홈페이지 소스의 google-site-verification, naver-site-verification 확인.
- 공개 페이지 canonical이 해당 페이지의 공개 주소인지 확인.
- /admin/의 noindex 유지 여부 확인.
- Google URL 검사와 네이버 수집·색인 리포트에서 진행 상황 확인.

등록·수집 요청은 검색 노출이나 순위를 보장하지 않는다.
로컬 빌드 검증은 실제 배포나 각 검색 서비스의 등록 완료를 의미하지 않는다.
