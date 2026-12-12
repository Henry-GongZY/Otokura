import Foundation

/// Self-contained dark-themed HTML5 drag-and-drop upload page served by `WiFiUploadServer`.
enum WiFiUploadWebPage {
    static let htmlData = Data(html.utf8)

    private static let html = """
    <!DOCTYPE html>
    <html lang="zh-CN">
    <head>
      <meta charset="UTF-8" />
      <meta name="viewport" content="width=device-width, initial-scale=1.0" />
      <title>PanMusic Wi-Fi 传歌</title>
      <style>
        :root {
          color-scheme: dark;
          --bg: #0e0e11; --card: #1a1a20; --accent: #ff6b2c;
          --text: #f3f3f5; --sub: #9a9aa6;
        }
        * { box-sizing: border-box; }
        body {
          margin: 0; font-family: -apple-system, BlinkMacSystemFont, sans-serif;
          background: var(--bg); color: var(--text);
        }
        main { max-width: 720px; margin: 40px auto; padding: 0 20px; }
        h1 { font-size: 28px; margin-bottom: 8px; }
        p.sub { color: var(--sub); margin-top: 0; }
        #dropzone {
          border: 2px dashed rgba(255, 107, 44, 0.55); border-radius: 18px;
          background: var(--card); padding: 48px 24px; text-align: center;
          transition: border-color 0.2s, background 0.2s; cursor: pointer;
        }
        #dropzone.active { border-color: var(--accent); background: #231b18; }
        button {
          margin-top: 16px; background: var(--accent); color: #fff; border: none;
          border-radius: 999px; padding: 10px 22px; font-size: 15px;
          font-weight: 600; cursor: pointer;
        }
        #status { margin: 16px 0; color: var(--sub); font-size: 14px; }
        progress { width: 100%; height: 8px; accent-color: var(--accent); display: none; }
        ul { list-style: none; padding: 0; margin-top: 24px; }
        li {
          background: var(--card); border-radius: 12px; padding: 12px 16px;
          margin-bottom: 10px; display: flex; justify-content: space-between;
          align-items: center;
        }
        .meta { color: var(--sub); font-size: 12px; }
      </style>
    </head>
    <body>
      <main>
        <h1>PanMusic Wi-Fi 无线传歌</h1>
        <p class="sub">拖拽音频文件（FLAC / ALAC / MP3 / M4A / WAV / AIFF / OGG / Opus）即可自动入库</p>
        <div id="dropzone">
          <div>拖拽音频文件到此处</div>
          <button id="pickBtn" type="button">选择文件</button>
          <input id="fileInput" type="file" multiple
                 accept="audio/*,.flac,.alac,.ape,.wv,.opus,.ogg" hidden />
        </div>
        <div id="status">等待上传...</div>
        <progress id="progressBar" max="100" value="0"></progress>
        <ul id="fileList"></ul>
      </main>
      <script>
        const dropzone = document.getElementById('dropzone');
        const input = document.getElementById('fileInput');
        const statusEl = document.getElementById('status');
        const progressEl = document.getElementById('progressBar');
        const listEl = document.getElementById('fileList');

        document.getElementById('pickBtn').onclick = () => input.click();
        input.onchange = () => uploadFiles(input.files);

        ['dragenter', 'dragover'].forEach(ev => dropzone.addEventListener(ev, e => {
          e.preventDefault(); dropzone.classList.add('active');
        }));
        ['dragleave', 'drop'].forEach(ev => dropzone.addEventListener(ev, e => {
          e.preventDefault(); dropzone.classList.remove('active');
        }));
        dropzone.addEventListener('drop', e => uploadFiles(e.dataTransfer.files));

        function formatBytes(n) {
          if (n < 1024) return n + ' B';
          if (n < 1048576) return (n / 1024).toFixed(1) + ' KB';
          return (n / 1048576).toFixed(2) + ' MB';
        }

        async function refreshFiles() {
          const res = await fetch('/api/files');
          if (!res.ok) return;
          const items = await res.json();
          listEl.innerHTML = items.map(item =>
            `<li><span>${item.fileName}</span>` +
            `<span class="meta">${formatBytes(item.fileSizeBytes)}</span></li>`
          ).join('');
        }

        function uploadFiles(files) {
          if (!files || files.length === 0) return;
          const form = new FormData();
          for (const f of files) form.append('file', f, f.name);
          const xhr = new XMLHttpRequest();
          xhr.open('POST', '/api/upload');
          progressEl.style.display = 'block';
          progressEl.value = 0;
          statusEl.textContent = `正在上传 ${files.length} 个文件...`;
          xhr.upload.onprogress = e => {
            if (e.lengthComputable) {
              progressEl.value = Math.round((e.loaded / e.total) * 100);
            }
          };
          xhr.onload = () => {
            if (xhr.status >= 200 && xhr.status < 300) {
              statusEl.textContent = '上传成功并已自动加入曲库';
              refreshFiles();
            } else {
              statusEl.textContent = '上传失败：HTTP ' + xhr.status;
            }
          };
          xhr.onerror = () => { statusEl.textContent = '网络传输中断'; };
          xhr.send(form);
        }
        refreshFiles();
      </script>
    </body>
    </html>
    """
}
