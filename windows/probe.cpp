// Readback probe for a specific hardware adapter, with optional D3D11 presentation.
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#define VK_NO_PROTOTYPES
#include <windows.h>
#include <d3d11.h>
#include <d3d12.h>
#include <dxgi1_2.h>
#include <wrl/client.h>
#include <vulkan/vulkan_core.h>
#include <algorithm>
#include <array>
#include <atomic>
#include <bit>
#include <charconv>
#include <chrono>
#include <cstdio>
#include <cstring>
#include <format>
#include <map>
#include <numeric>
#include <stdexcept>
#include <thread>
#include <vector>

#include "../dist/d3d-vs.h"
#include "../dist/d3d-ps.h"
alignas(4)
#include "../dist/vk-vs.h"
alignas(4)
#include "../dist/vk-ps.h"

using Microsoft::WRL::ComPtr;
using std::runtime_error;

static void check(long code, const char *operation) {
    if (code)
        throw runtime_error(std::format("{} returned {} (0x{:08x})", operation, code, UINT(code)));
}
#define CHECK(call) check((call), #call)

constexpr UINT size = 64;
constexpr DXGI_FORMAT format = DXGI_FORMAT_R8G8B8A8_UNORM;
using Clock = std::chrono::steady_clock;
using Milliseconds = std::chrono::duration<double, std::milli>;
struct Options {
    UINT rounds = 1, seed = 0, seconds = 0, batch = 0;
    bool window = false, json = false;
    const char *stop = nullptr;
    LUID luid{};
};
static std::atomic<bool> failed = false;

static auto utcMs() {
    return std::chrono::duration_cast<std::chrono::milliseconds>(
        std::chrono::system_clock::now().time_since_epoch()).count();
}

static std::string luidText(LUID luid) {
    return std::format("{:08x}{:08x}", ULONG(luid.HighPart), luid.LowPart);
}

static void failure(const Options &opt, const char *api, const std::exception &e) {
    failed = true;
    if (!opt.json) {
        fprintf(stderr, "FAIL %s %s\n", api, e.what());
        return;
    }
    std::string message;
    for (char c : std::string_view(e.what())) {
        if (c == '"' || c == '\\')
            message += '\\';
        message += c < ' ' ? '?' : c;
    }
    printf("{\"api\":\"%s\",\"ok\":false,\"luid\":\"%s\",\"seed\":%u,\"error\":\"%s\"}\n",
           api, luidText(opt.luid).c_str(), opt.seed, message.c_str());
}

template <typename Test> static void frames(const Options &opt, const char *api, Test frame) {
    std::vector<double> samples;
    // Keep a sparse histogram for long runs, never average percentiles across batches.
    std::map<UINT64, UINT> histogram;
    double total = 0;
    // Periodically flush metrics even during long-running interactive sessions.
    const UINT limit = opt.batch ? opt.batch : opt.stop ? 500 : 1000000;
    auto deadline = Clock::now() + std::chrono::seconds(opt.seconds ? opt.seconds : 86400);
    for (UINT count = 0;;) {
        auto start = utcMs();
        auto begin = Clock::now(), now = begin;
        bool done;
        do {
            auto before = Clock::now();
            frame(count++);
            now = Clock::now();
            samples.push_back(Milliseconds(now - before).count());
            done = count >= opt.rounds && (failed || (!opt.seconds && !opt.stop) || now >= deadline);
        } while (!done && samples.size() < limit);

        auto end = utcMs();
        double elapsed = Milliseconds(now - begin).count();
        if (opt.stop && count >= opt.rounds && GetFileAttributesA(opt.stop) != INVALID_FILE_ATTRIBUTES)
            done = true;
        double sum = std::accumulate(samples.begin(), samples.end(), 0.);
        double mean = sum / double(samples.size());
        std::sort(samples.begin(), samples.end());
        auto p = [&](size_t rank) { return samples[(samples.size() * rank - 1) / 100]; };
        if (opt.json) {
            total += sum;
            for (auto ms : samples)
                ++histogram[UINT64(ms * 1000 + .5)];
            std::string summary;
            if (done) {
                auto percentile = [&](UINT64 rank) {
                    UINT64 seen = 0;
                    for (auto [us, frequency] : histogram) {
                        seen += frequency;
                        if (seen * 100 >= count * rank)
                            return double(us) / 1000;
                    }
                    throw runtime_error("empty histogram");
                };
                summary = std::format(",\"total_mean_ms\":{:.6f},\"total_p95_ms\":{:.3f},\"total_p99_ms\":{:.3f}",
                                      total / count, percentile(95), percentile(99));
            }
            printf("{\"api\":\"%s\",\"ok\":true,\"seed\":%u,\"luid\":\"%s\",\"rounds\":%zu,"
                   "\"mean_ms\":%.6f,\"p95_ms\":%.6f,\"p99_ms\":%.6f,\"elapsed_ms\":%.6f,"
                   "\"start_ms\":%lld,\"end_ms\":%lld%s}\n",
                   api, opt.seed, luidText(opt.luid).c_str(), samples.size(), mean, p(95), p(99),
                   elapsed, start, end, summary.c_str());
        } else {
            printf("PASS %s rounds=%zu mean_ms=%.6f p95_ms=%.6f p99_ms=%.6f\n",
                   api, samples.size(), mean, p(95), p(99));
        }
        samples.clear();
        if (done)
            break;
    }
}

// Exact UNORM values. Keep blue nonzero so no background equals the red square.
static UINT pattern(const Options &opt, UINT round) {
    return 0xff800000u | ((opt.seed * 123457u + round * 7919u) & 0x7fffffu);
}

static std::array<float, 4> clearColor(UINT color) {
    return {float(color & 255) / 255, float((color >> 8) & 255) / 255,
            float((color >> 16) & 255) / 255, 1};
}

static void pixels(const void *data, UINT pitch, UINT round, UINT color) {
    for (UINT y = 0; y < size; ++y) {
        auto line = reinterpret_cast<const UINT *>(static_cast<const BYTE *>(data) + y * pitch);
        for (UINT x = 0; x < size; ++x) {
            bool square = x >= size / 4 && x < size * 3 / 4 && y >= size / 4 && y < size * 3 / 4;
            UINT expected = square ? 0xff0000ffu : color;
            if (line[x] != expected)
                throw runtime_error(std::format("round {} ({},{}) expected {:08x} got {:08x}",
                                                round + 1, x, y, expected, line[x]));
        }
    }
}

static ComPtr<IDXGIAdapter1> selectAdapter(UINT vendor, UINT device, Options &opt) {
    ComPtr<IDXGIFactory1> factory;
    CHECK(CreateDXGIFactory1(IID_PPV_ARGS(&factory)));
    for (UINT i = 0;; ++i) {
        ComPtr<IDXGIAdapter1> adapter;
        HRESULT hr = factory->EnumAdapters1(i, &adapter);
        if (hr == DXGI_ERROR_NOT_FOUND)
            throw runtime_error("no matching DXGI hardware adapter");
        CHECK(hr);
        DXGI_ADAPTER_DESC1 desc;
        CHECK(adapter->GetDesc1(&desc));
        if (desc.VendorId != vendor || desc.DeviceId != device ||
            (desc.Flags & DXGI_ADAPTER_FLAG_SOFTWARE))
            continue;
        opt.luid = desc.AdapterLuid;
        if (!opt.json)
            printf("GPU %04x:%04x LUID=%08lx%08lx %ls\n", vendor, device,
                   ULONG(opt.luid.HighPart), opt.luid.LowPart, desc.Description);
        return adapter;
    }
}

static void d3d11(IDXGIAdapter1 *adapter, const Options &opt) {
    ComPtr<ID3D11Device> dev;
    ComPtr<ID3D11DeviceContext> ctx;
    CHECK(D3D11CreateDevice(adapter, D3D_DRIVER_TYPE_UNKNOWN, nullptr, 0, nullptr, 0,
                            D3D11_SDK_VERSION, &dev, nullptr, &ctx));
    D3D11_TEXTURE2D_DESC desc{size, size, 1, 1, format, {1, 0}, D3D11_USAGE_DEFAULT,
                              D3D11_BIND_RENDER_TARGET};
    ComPtr<ID3D11Texture2D> target, staging;
    ComPtr<ID3D11RenderTargetView> view;
    CHECK(dev->CreateTexture2D(&desc, nullptr, &target));
    CHECK(dev->CreateRenderTargetView(target.Get(), nullptr, &view));
    desc.Usage = D3D11_USAGE_STAGING;
    desc.BindFlags = 0;
    desc.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
    CHECK(dev->CreateTexture2D(&desc, nullptr, &staging));
    ComPtr<IDXGISwapChain> swap;
    HWND window = nullptr;
    if (opt.window) {
        window = CreateWindowW(L"STATIC", L"Hardware readback - D3D11", WS_OVERLAPPEDWINDOW | WS_VISIBLE,
                               CW_USEDEFAULT, CW_USEDEFAULT, 960, 720, nullptr, nullptr, nullptr, nullptr);
        if (!window)
            throw runtime_error("CreateWindow failed");
        ComPtr<IDXGIFactory1> factory;
        CHECK(adapter->GetParent(IID_PPV_ARGS(&factory)));
        DXGI_SWAP_CHAIN_DESC sc{};
        sc.BufferDesc = {size, size, {}, format};
        sc.SampleDesc.Count = 1;
        sc.BufferUsage = DXGI_USAGE_RENDER_TARGET_OUTPUT;
        sc.BufferCount = 2;
        sc.OutputWindow = window;
        sc.Windowed = TRUE;
        sc.SwapEffect = DXGI_SWAP_EFFECT_FLIP_DISCARD;
        CHECK(factory->CreateSwapChain(dev.Get(), &sc, &swap));
    }
    ComPtr<ID3D11VertexShader> vertex;
    ComPtr<ID3D11PixelShader> pixel;
    CHECK(dev->CreateVertexShader(d3dVS, sizeof d3dVS, nullptr, &vertex));
    CHECK(dev->CreatePixelShader(d3dPS, sizeof d3dPS, nullptr, &pixel));
    D3D11_VIEWPORT viewport{0, 0, size, size, 0, 1};
    ctx->RSSetViewports(1, &viewport);
    ctx->OMSetRenderTargets(1, view.GetAddressOf(), nullptr);
    ctx->VSSetShader(vertex.Get(), nullptr, 0);
    ctx->PSSetShader(pixel.Get(), nullptr, 0);
    ctx->IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLESTRIP);
    frames(opt, "D3D11", [&](UINT i) {
        UINT color = pattern(opt, i);
        ctx->ClearRenderTargetView(view.Get(), clearColor(color).data());
        ctx->Draw(4, 0);
        ctx->CopyResource(staging.Get(), target.Get());
        D3D11_MAPPED_SUBRESOURCE mapped;
        CHECK(ctx->Map(staging.Get(), 0, D3D11_MAP_READ, 0, &mapped));
        pixels(mapped.pData, mapped.RowPitch, i, color);
        ctx->Unmap(staging.Get(), 0);
        if (swap) {
            MSG msg;
            while (PeekMessage(&msg, nullptr, 0, 0, PM_REMOVE)) {
                TranslateMessage(&msg);
                DispatchMessage(&msg);
            }
            if (!IsWindowVisible(window))
                throw runtime_error("presentation window closed");
            ComPtr<ID3D11Texture2D> back;
            CHECK(swap->GetBuffer(0, IID_PPV_ARGS(&back)));
            ctx->CopyResource(back.Get(), target.Get());
            CHECK(swap->Present(1, 0));
        }
    });
    swap.Reset();
    if (window)
        DestroyWindow(window);
}

static void d3d12(IDXGIAdapter1 *adapter, const Options &opt) {
    ComPtr<ID3D12Device> dev;
    CHECK(D3D12CreateDevice(adapter, D3D_FEATURE_LEVEL_11_0, IID_PPV_ARGS(&dev)));
    D3D12_COMMAND_QUEUE_DESC qd{};
    ComPtr<ID3D12CommandQueue> queue;
    ComPtr<ID3D12CommandAllocator> alloc;
    ComPtr<ID3D12GraphicsCommandList> cmd;
    ComPtr<ID3D12Fence> fence;
    CHECK(dev->CreateCommandQueue(&qd, IID_PPV_ARGS(&queue)));
    CHECK(dev->CreateCommandAllocator(qd.Type, IID_PPV_ARGS(&alloc)));
    CHECK(dev->CreateFence(0, D3D12_FENCE_FLAG_NONE, IID_PPV_ARGS(&fence)));

    ComPtr<ID3D12Resource> target, staging;
    D3D12_HEAP_PROPERTIES heap{D3D12_HEAP_TYPE_DEFAULT};
    heap.CreationNodeMask = heap.VisibleNodeMask = 1;
    D3D12_RESOURCE_DESC tex{D3D12_RESOURCE_DIMENSION_TEXTURE2D, 0, size, size, 1, 1, format,
                            {1, 0}, D3D12_TEXTURE_LAYOUT_UNKNOWN, D3D12_RESOURCE_FLAG_ALLOW_RENDER_TARGET};
    CHECK(dev->CreateCommittedResource(&heap, D3D12_HEAP_FLAG_NONE, &tex,
                                       D3D12_RESOURCE_STATE_RENDER_TARGET, nullptr, IID_PPV_ARGS(&target)));
    D3D12_TEXTURE_COPY_LOCATION src{target.Get(), D3D12_TEXTURE_COPY_TYPE_SUBRESOURCE_INDEX}, dst{};
    dst.Type = D3D12_TEXTURE_COPY_TYPE_PLACED_FOOTPRINT;
    UINT64 bytes;
    dev->GetCopyableFootprints(&tex, 0, 1, 0, &dst.PlacedFootprint, nullptr, nullptr, &bytes);
    heap.Type = D3D12_HEAP_TYPE_READBACK;
    D3D12_RESOURCE_DESC buf{D3D12_RESOURCE_DIMENSION_BUFFER, 0, bytes, 1, 1, 1,
                            DXGI_FORMAT_UNKNOWN, {1, 0}, D3D12_TEXTURE_LAYOUT_ROW_MAJOR};
    CHECK(dev->CreateCommittedResource(&heap, D3D12_HEAP_FLAG_NONE, &buf,
                                       D3D12_RESOURCE_STATE_COPY_DEST, nullptr, IID_PPV_ARGS(&staging)));
    dst.pResource = staging.Get();
    D3D12_DESCRIPTOR_HEAP_DESC hd{D3D12_DESCRIPTOR_HEAP_TYPE_RTV, 1};
    ComPtr<ID3D12DescriptorHeap> views;
    CHECK(dev->CreateDescriptorHeap(&hd, IID_PPV_ARGS(&views)));
    auto view = views->GetCPUDescriptorHandleForHeapStart();
    dev->CreateRenderTargetView(target.Get(), nullptr, view);

    D3D12_ROOT_SIGNATURE_DESC rd{};
    ComPtr<ID3DBlob> signature;
    ComPtr<ID3D12RootSignature> root;
    CHECK(D3D12SerializeRootSignature(&rd, D3D_ROOT_SIGNATURE_VERSION_1, &signature, nullptr));
    CHECK(dev->CreateRootSignature(0, signature->GetBufferPointer(), signature->GetBufferSize(),
                                   IID_PPV_ARGS(&root)));
    D3D12_GRAPHICS_PIPELINE_STATE_DESC pd{};
    pd.pRootSignature = root.Get();
    pd.VS = {d3dVS, sizeof d3dVS};
    pd.PS = {d3dPS, sizeof d3dPS};
    pd.RasterizerState.FillMode = D3D12_FILL_MODE_SOLID;
    pd.RasterizerState.CullMode = D3D12_CULL_MODE_NONE;
    pd.RasterizerState.DepthClipEnable = TRUE;
    pd.BlendState.RenderTarget[0].RenderTargetWriteMask = D3D12_COLOR_WRITE_ENABLE_ALL;
    pd.SampleMask = UINT_MAX;
    pd.PrimitiveTopologyType = D3D12_PRIMITIVE_TOPOLOGY_TYPE_TRIANGLE;
    pd.NumRenderTargets = 1;
    pd.RTVFormats[0] = format;
    pd.SampleDesc.Count = 1;
    ComPtr<ID3D12PipelineState> pipeline;
    CHECK(dev->CreateGraphicsPipelineState(&pd, IID_PPV_ARGS(&pipeline)));
    CHECK(dev->CreateCommandList(0, qd.Type, alloc.Get(), pipeline.Get(), IID_PPV_ARGS(&cmd)));
    D3D12_VIEWPORT viewport{0, 0, size, size, 0, 1};
    RECT scissor{0, 0, size, size};
    D3D12_RESOURCE_BARRIER barrier{};
    barrier.Transition = {target.Get(), 0, D3D12_RESOURCE_STATE_RENDER_TARGET, D3D12_RESOURCE_STATE_COPY_SOURCE};
    HANDLE event = CreateEvent(nullptr, FALSE, FALSE, nullptr);
    if (!event)
        throw runtime_error("CreateEvent failed");
    frames(opt, "D3D12", [&](UINT i) {
        UINT color = pattern(opt, i);
        if (i) {
            CHECK(alloc->Reset());
            CHECK(cmd->Reset(alloc.Get(), pipeline.Get()));
        }
        cmd->ClearRenderTargetView(view, clearColor(color).data(), 0, nullptr);
        cmd->RSSetViewports(1, &viewport);
        cmd->RSSetScissorRects(1, &scissor);
        cmd->OMSetRenderTargets(1, &view, FALSE, nullptr);
        cmd->SetGraphicsRootSignature(root.Get());
        cmd->IASetPrimitiveTopology(D3D_PRIMITIVE_TOPOLOGY_TRIANGLESTRIP);
        cmd->DrawInstanced(4, 1, 0, 0);
        cmd->ResourceBarrier(1, &barrier);
        cmd->CopyTextureRegion(&dst, 0, 0, 0, &src, nullptr);
        std::swap(barrier.Transition.StateBefore, barrier.Transition.StateAfter);
        cmd->ResourceBarrier(1, &barrier);
        std::swap(barrier.Transition.StateBefore, barrier.Transition.StateAfter);
        CHECK(cmd->Close());
        ID3D12CommandList *lists[] = {cmd.Get()};
        queue->ExecuteCommandLists(1, lists);
        CHECK(queue->Signal(fence.Get(), i + 1));
        CHECK(fence->SetEventOnCompletion(i + 1, event));
        if (WaitForSingleObject(event, 10000) != WAIT_OBJECT_0)
            throw runtime_error("D3D12 fence wait failed or timed out");
        CHECK(dev->GetDeviceRemovedReason());
        void *data;
        CHECK(staging->Map(0, nullptr, &data));
        pixels(data, dst.PlacedFootprint.Footprint.RowPitch, i, color);
        D3D12_RANGE written{};
        staging->Unmap(0, &written);
    });
    CloseHandle(event);
}

// Load optional APIs independently. Missing drivers must produce a test failure
// without preventing the other APIs from running.
static HMODULE driver(const char *name) {
    HMODULE dll = LoadLibraryExA(name, nullptr, LOAD_LIBRARY_SEARCH_SYSTEM32);
    if (!dll)
        throw runtime_error(std::format("cannot load {} (Win32 {})", name, GetLastError()));
    return dll;
}

template <typename T> static T symbol(HMODULE dll, const char *name) {
    auto fn = GetProcAddress(dll, name);
    if (!fn)
        throw runtime_error(std::format("missing entry point {}", name));
    return std::bit_cast<T>(fn);
}

#define VK(name) symbol<PFN_##name>(dll, #name)
static void vulkan(const Options &opt, UINT vendor, UINT device, bool raster) {
    auto dll = driver("vulkan-1.dll");
    VkApplicationInfo app{VK_STRUCTURE_TYPE_APPLICATION_INFO};
    app.apiVersion = VK_API_VERSION_1_1;
    VkInstanceCreateInfo ci{VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO};
    ci.pApplicationInfo = &app;
    VkInstance instance;
    CHECK(VK(vkCreateInstance)(&ci, nullptr, &instance));
    UINT n = 0;
    CHECK(VK(vkEnumeratePhysicalDevices)(instance, &n, nullptr));
    std::vector<VkPhysicalDevice> devices(n);
    CHECK(VK(vkEnumeratePhysicalDevices)(instance, &n, devices.data()));
    VkPhysicalDevice gpu = nullptr;
    for (auto candidate : devices) {
        VkPhysicalDeviceIDProperties id{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_ID_PROPERTIES};
        VkPhysicalDeviceProperties2 info{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PROPERTIES_2, &id};
        VK(vkGetPhysicalDeviceProperties2)(candidate, &info);
        if (info.properties.vendorID == vendor && info.properties.deviceID == device &&
            info.properties.deviceType != VK_PHYSICAL_DEVICE_TYPE_CPU && id.deviceLUIDValid &&
            !memcmp(id.deviceLUID, &opt.luid, sizeof(opt.luid))) {
            gpu = candidate;
            break;
        }
    }
    if (!gpu)
        throw runtime_error("no Vulkan GPU with matching DXGI LUID");

    VK(vkGetPhysicalDeviceQueueFamilyProperties)(gpu, &n, nullptr);
    std::vector<VkQueueFamilyProperties> queues(n);
    VK(vkGetPhysicalDeviceQueueFamilyProperties)(gpu, &n, queues.data());
    UINT family = 0;
    while (family < n && !(queues[family].queueFlags & VK_QUEUE_GRAPHICS_BIT))
        ++family;
    if (family == n)
        throw runtime_error("no Vulkan graphics queue");
    float priority = 1;
    VkDeviceQueueCreateInfo qi{VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO, nullptr, 0, family, 1, &priority};
    VkDeviceCreateInfo di{VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO, nullptr, 0, 1, &qi};
    VkDevice dev;
    CHECK(VK(vkCreateDevice)(gpu, &di, nullptr, &dev));
    VkQueue queue;
    VK(vkGetDeviceQueue)(dev, family, 0, &queue);

    constexpr UINT bytes = size * size * sizeof(UINT);
    VkBufferCreateInfo bi{VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO, nullptr, 0, bytes, VK_BUFFER_USAGE_TRANSFER_DST_BIT};
    VkBuffer buffer;
    CHECK(VK(vkCreateBuffer)(dev, &bi, nullptr, &buffer));
    VkMemoryRequirements req;
    VkPhysicalDeviceMemoryProperties props;
    VK(vkGetBufferMemoryRequirements)(dev, buffer, &req);
    VK(vkGetPhysicalDeviceMemoryProperties)(gpu, &props);
    auto allocate = [&](VkMemoryPropertyFlags flags) {
        UINT type = 0;
        while (type < props.memoryTypeCount &&
               (!(req.memoryTypeBits & (1u << type)) || (props.memoryTypes[type].propertyFlags & flags) != flags))
            ++type;
        if (type == props.memoryTypeCount)
            throw runtime_error("no compatible Vulkan memory type");
        VkMemoryAllocateInfo ai{VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO, nullptr, req.size, type};
        VkDeviceMemory result;
        CHECK(VK(vkAllocateMemory)(dev, &ai, nullptr, &result));
        return result;
    };
    auto memory = allocate(VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT);
    CHECK(VK(vkBindBufferMemory)(dev, buffer, memory, 0));
    void *data;
    CHECK(VK(vkMapMemory)(dev, memory, 0, bytes, 0, &data));

    // Use the same HLSL square and clear colour as both Direct3D pipelines.
    VkImage image{};
    VkDeviceMemory imageMemory{};
    VkImageView view{};
    VkRenderPass pass{};
    VkFramebuffer fb{};
    VkPipelineLayout layout{};
    VkPipeline pipeline{};
    VkExtent2D extent{size, size};
    if (raster) {
        constexpr auto rgba = VK_FORMAT_R8G8B8A8_UNORM;
        VkImageCreateInfo ii{VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO};
        ii.imageType = VK_IMAGE_TYPE_2D;
        ii.format = rgba;
        ii.extent = {size, size, 1};
        ii.mipLevels = ii.arrayLayers = 1;
        ii.samples = VK_SAMPLE_COUNT_1_BIT;
        ii.usage = VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT | VK_IMAGE_USAGE_TRANSFER_SRC_BIT;
        CHECK(VK(vkCreateImage)(dev, &ii, nullptr, &image));
        VK(vkGetImageMemoryRequirements)(dev, image, &req);
        imageMemory = allocate(VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT);
        CHECK(VK(vkBindImageMemory)(dev, image, imageMemory, 0));
        VkImageViewCreateInfo vi{VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO};
        vi.image = image;
        vi.viewType = VK_IMAGE_VIEW_TYPE_2D;
        vi.format = rgba;
        vi.subresourceRange = {VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1};
        CHECK(VK(vkCreateImageView)(dev, &vi, nullptr, &view));

        VkAttachmentDescription attachment{};
        attachment.format = rgba;
        attachment.samples = VK_SAMPLE_COUNT_1_BIT;
        attachment.loadOp = VK_ATTACHMENT_LOAD_OP_CLEAR;
        attachment.storeOp = VK_ATTACHMENT_STORE_OP_STORE;
        attachment.finalLayout = VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL;
        VkAttachmentReference ref{0, VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL};
        VkSubpassDescription subpass{};
        subpass.pipelineBindPoint = VK_PIPELINE_BIND_POINT_GRAPHICS;
        subpass.colorAttachmentCount = 1;
        subpass.pColorAttachments = &ref;
        VkSubpassDependency dep{0, VK_SUBPASS_EXTERNAL, VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT,
                                VK_PIPELINE_STAGE_TRANSFER_BIT, VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT,
                                VK_ACCESS_TRANSFER_READ_BIT};
        VkRenderPassCreateInfo rp{VK_STRUCTURE_TYPE_RENDER_PASS_CREATE_INFO, nullptr, 0,
                                  1, &attachment, 1, &subpass, 1, &dep};
        CHECK(VK(vkCreateRenderPass)(dev, &rp, nullptr, &pass));
        VkFramebufferCreateInfo fi{VK_STRUCTURE_TYPE_FRAMEBUFFER_CREATE_INFO, nullptr, 0,
                                   pass, 1, &view, size, size, 1};
        CHECK(VK(vkCreateFramebuffer)(dev, &fi, nullptr, &fb));

        auto shader = [&](const auto &code) {
            VkShaderModuleCreateInfo sm{VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO, nullptr, 0,
                                        sizeof code, reinterpret_cast<const UINT *>(code)};
            VkShaderModule module;
            CHECK(VK(vkCreateShaderModule)(dev, &sm, nullptr, &module));
            return module;
        };
        VkPipelineShaderStageCreateInfo stages[] = {
            {VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO, nullptr, 0,
             VK_SHADER_STAGE_VERTEX_BIT, shader(vkVS), "vs"},
            {VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO, nullptr, 0,
             VK_SHADER_STAGE_FRAGMENT_BIT, shader(vkPS), "ps"},
        };
        VkPipelineLayoutCreateInfo li{VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO};
        CHECK(VK(vkCreatePipelineLayout)(dev, &li, nullptr, &layout));
        VkPipelineVertexInputStateCreateInfo input{VK_STRUCTURE_TYPE_PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO};
        VkPipelineInputAssemblyStateCreateInfo assembly{VK_STRUCTURE_TYPE_PIPELINE_INPUT_ASSEMBLY_STATE_CREATE_INFO};
        assembly.topology = VK_PRIMITIVE_TOPOLOGY_TRIANGLE_STRIP;
        VkViewport viewport{0, 0, size, size, 0, 1};
        VkRect2D scissor{{0, 0}, extent};
        VkPipelineViewportStateCreateInfo viewportState{VK_STRUCTURE_TYPE_PIPELINE_VIEWPORT_STATE_CREATE_INFO,
                                                        nullptr, 0, 1, &viewport, 1, &scissor};
        VkPipelineRasterizationStateCreateInfo rs{VK_STRUCTURE_TYPE_PIPELINE_RASTERIZATION_STATE_CREATE_INFO};
        rs.lineWidth = 1;
        VkPipelineMultisampleStateCreateInfo ms{VK_STRUCTURE_TYPE_PIPELINE_MULTISAMPLE_STATE_CREATE_INFO};
        ms.rasterizationSamples = VK_SAMPLE_COUNT_1_BIT;
        VkPipelineColorBlendAttachmentState blend{};
        blend.colorWriteMask = 0xf;
        VkPipelineColorBlendStateCreateInfo color{VK_STRUCTURE_TYPE_PIPELINE_COLOR_BLEND_STATE_CREATE_INFO};
        color.attachmentCount = 1;
        color.pAttachments = &blend;
        VkGraphicsPipelineCreateInfo desc{VK_STRUCTURE_TYPE_GRAPHICS_PIPELINE_CREATE_INFO};
        desc.stageCount = 2;
        desc.pStages = stages;
        desc.pVertexInputState = &input;
        desc.pInputAssemblyState = &assembly;
        desc.pViewportState = &viewportState;
        desc.pRasterizationState = &rs;
        desc.pMultisampleState = &ms;
        desc.pColorBlendState = &color;
        desc.layout = layout;
        desc.renderPass = pass;
        CHECK(VK(vkCreateGraphicsPipelines)(dev, nullptr, 1, &desc, nullptr, &pipeline));
        for (auto &stage : stages)
            VK(vkDestroyShaderModule)(dev, stage.module, nullptr);
    }

    VkCommandPoolCreateInfo pi{VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO, nullptr,
                               VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT, family};
    VkCommandPool pool;
    CHECK(VK(vkCreateCommandPool)(dev, &pi, nullptr, &pool));
    VkCommandBufferAllocateInfo cai{VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO, nullptr,
                                    pool, VK_COMMAND_BUFFER_LEVEL_PRIMARY, 1};
    VkCommandBuffer cmd;
    CHECK(VK(vkAllocateCommandBuffers)(dev, &cai, &cmd));
    VkCommandBufferBeginInfo begin{VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO};
    VkMemoryBarrier barrier{VK_STRUCTURE_TYPE_MEMORY_BARRIER, nullptr, VK_ACCESS_TRANSFER_WRITE_BIT,
                            VK_ACCESS_HOST_READ_BIT};
    VkSubmitInfo submit{VK_STRUCTURE_TYPE_SUBMIT_INFO};
    submit.commandBufferCount = 1;
    submit.pCommandBuffers = &cmd;
    VkFenceCreateInfo fi{VK_STRUCTURE_TYPE_FENCE_CREATE_INFO};
    VkFence fence;
    CHECK(VK(vkCreateFence)(dev, &fi, nullptr, &fence));
    frames(opt, raster ? "VulkanRaster" : "VulkanBuffer", [&](UINT i) {
        UINT value = pattern(opt, i);
        CHECK(VK(vkBeginCommandBuffer)(cmd, &begin));
        if (raster) {
            VkClearValue clear{};
            auto rgba = clearColor(value);
            std::copy(rgba.begin(), rgba.end(), clear.color.float32);
            VkRenderPassBeginInfo info{VK_STRUCTURE_TYPE_RENDER_PASS_BEGIN_INFO, nullptr, pass, fb,
                                       {{0, 0}, extent}, 1, &clear};
            VK(vkCmdBeginRenderPass)(cmd, &info, VK_SUBPASS_CONTENTS_INLINE);
            VK(vkCmdBindPipeline)(cmd, VK_PIPELINE_BIND_POINT_GRAPHICS, pipeline);
            VK(vkCmdDraw)(cmd, 4, 1, 0, 0);
            VK(vkCmdEndRenderPass)(cmd);
            VkBufferImageCopy copy{};
            copy.imageSubresource = {VK_IMAGE_ASPECT_COLOR_BIT, 0, 0, 1};
            copy.imageExtent = {size, size, 1};
            VK(vkCmdCopyImageToBuffer)(cmd, image, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, buffer, 1, &copy);
        } else {
            VK(vkCmdFillBuffer)(cmd, buffer, 0, bytes, value);
        }
        VK(vkCmdPipelineBarrier)(cmd, VK_PIPELINE_STAGE_TRANSFER_BIT, VK_PIPELINE_STAGE_HOST_BIT,
                                 0, 1, &barrier, 0, nullptr, 0, nullptr);
        CHECK(VK(vkEndCommandBuffer)(cmd));
        CHECK(VK(vkQueueSubmit)(queue, 1, &submit, fence));
        CHECK(VK(vkWaitForFences)(dev, 1, &fence, VK_TRUE, 10000000000ull));
        if (raster)
            pixels(data, size * sizeof(UINT), i, value);
        else
            for (UINT j = 0; j < bytes / sizeof(UINT); ++j)
                if (static_cast<const UINT *>(data)[j] != value)
                    throw runtime_error(std::format("round {} word {} mismatch", i + 1, j));
        CHECK(VK(vkResetFences)(dev, 1, &fence));
    });
    if (raster) {
        VK(vkDestroyPipeline)(dev, pipeline, nullptr);
        VK(vkDestroyPipelineLayout)(dev, layout, nullptr);
        VK(vkDestroyFramebuffer)(dev, fb, nullptr);
        VK(vkDestroyRenderPass)(dev, pass, nullptr);
        VK(vkDestroyImageView)(dev, view, nullptr);
        VK(vkDestroyImage)(dev, image, nullptr);
        VK(vkFreeMemory)(dev, imageMemory, nullptr);
    }
    VK(vkDestroyFence)(dev, fence, nullptr);
    VK(vkDestroyCommandPool)(dev, pool, nullptr);
    VK(vkUnmapMemory)(dev, memory);
    VK(vkDestroyBuffer)(dev, buffer, nullptr);
    VK(vkFreeMemory)(dev, memory, nullptr);
    VK(vkDestroyDevice)(dev, nullptr);
    VK(vkDestroyInstance)(instance, nullptr);
}
#undef VK

// CUDA Driver API on x64. The installed NVIDIA driver JIT-compiles the PTX.
#define CU(name, ...) symbol<int(WINAPI *)(__VA_ARGS__)>(dll, #name)
static void cuda(const Options &opt) {
    LUID luid = opt.luid;
    auto dll = driver("nvcuda.dll");
    CHECK(CU(cuInit, UINT)(0));
    int count;
    CHECK(CU(cuDeviceGetCount, int *)(&count));
    int dev = -1;
    for (int i = 0; i < count; ++i) {
        int candidate;
        char id[sizeof(LUID)];
        UINT mask;
        CHECK(CU(cuDeviceGet, int *, int)(&candidate, i));
        CHECK(CU(cuDeviceGetLuid, char *, UINT *, int)(id, &mask, candidate));
        if (!memcmp(id, &luid, sizeof(luid))) {
            dev = candidate;
            break;
        }
    }
    if (dev < 0)
        throw runtime_error("no CUDA GPU with matching DXGI LUID");
    const char ptx[] = R"(
        .version 7.0
        .target sm_80
        .address_size 64
        .visible .entry add_index(.param .u64 dst, .param .u32 seed) {
            .reg .u64 %ptr, %offset;
            .reg .u32 %idx, %val;
            ld.param.u64 %ptr, [dst];
            ld.param.u32 %val, [seed];
            mov.u32 %idx, %tid.x;
            add.u32 %val, %val, %idx;
            mul.wide.u32 %offset, %idx, 4;
            add.u64 %ptr, %ptr, %offset;
            st.global.u32 [%ptr], %val;
            ret;
        }
    )";
    void *ctx, *module, *kernel;
    CHECK(CU(cuCtxCreate_v2, void **, UINT, int)(&ctx, 0, dev));
    CHECK(CU(cuModuleLoadData, void **, const void *)(&module, ptx));
    CHECK(CU(cuModuleGetFunction, void **, void *, const char *)(&kernel, module, "add_index"));
    auto launch = CU(cuLaunchKernel, void *, UINT, UINT, UINT, UINT, UINT, UINT, UINT, void *, void **, void **);
    UINT result[256];
    UINT64 ptr;
    CHECK(CU(cuMemAlloc_v2, UINT64 *, size_t)(&ptr, sizeof(result)));
    frames(opt, "CUDA", [&](UINT i) {
        UINT seed = 1234 + opt.seed + i;
        void *args[] = {&ptr, &seed};
        CHECK(launch(kernel, 1, 1, 1, 256, 1, 1, 0, nullptr, args, nullptr));
        CHECK(CU(cuMemcpyDtoH_v2, void *, UINT64, size_t)(result, ptr, sizeof(result)));
        for (UINT j = 0; j < 256; ++j)
            if (result[j] != seed + j)
                throw runtime_error(std::format("round {} element {} mismatch", i + 1, j));
    });
    CHECK(CU(cuMemFree_v2, UINT64)(ptr));
    CHECK(CU(cuModuleUnload, void *)(module));
    CHECK(CU(cuCtxDestroy_v2, void *)(ctx));
}
#undef CU

static bool number(const char *s, UINT &out, int base = 10) {
    auto end = s + strlen(s);
    auto [pos, error] = std::from_chars(s, end, out, base);
    return error == std::errc{} && pos == end;
}

int main(int argc, char **argv) {
    Options opt;
    UINT vendor = 0, device = 0;
    std::string pci = argc > 1 ? argv[1] : "";
    bool valid = pci.size() == 9 && pci[4] == ':' && number(pci.substr(0, 4).c_str(), vendor, 16) &&
                 number(pci.c_str() + 5, device, 16);
    for (int i = 2; valid && i < argc; ++i) {
        std::string_view arg = argv[i];
        if (arg == "--json")
            opt.json = true;
        else if (arg == "--window")
            opt.window = true;
        else if (arg == "--seconds" && i + 1 < argc)
            valid = number(argv[++i], opt.seconds) && opt.seconds;
        else if (arg == "--seed" && i + 1 < argc)
            valid = number(argv[++i], opt.seed);
        else if (arg == "--batch" && i + 1 < argc)
            valid = number(argv[++i], opt.batch) && opt.batch;
        else if (arg == "--stop-file" && i + 1 < argc)
            opt.stop = argv[++i];
        else
            valid = i == 2 && number(argv[i], opt.rounds) && opt.rounds;
    }
    if (!valid) {
        fprintf(stderr, "Usage: probe.exe vvvv:dddd [rounds] [--seed N] [--seconds N] [--batch N] "
                        "[--stop-file PATH] [--json] [--window]\n");
        return 2;
    }
    setvbuf(stdout, nullptr, _IONBF, 0);
    ComPtr<IDXGIAdapter1> adapter;
    try {
        adapter = selectAdapter(vendor, device, opt);
    } catch (const std::exception &e) {
        failure(opt, "DXGI", e);
        return 1;
    }
    std::vector<std::jthread> workers;
    auto run = [&](const char *api, auto test) {
        workers.emplace_back([&, api, test] {
            try {
                test();
            } catch (const std::exception &e) {
                failure(opt, api, e);
            }
        });
    };
    run("D3D11", [&] { d3d11(adapter.Get(), opt); });
    run("D3D12", [&] { d3d12(adapter.Get(), opt); });
    run("VulkanBuffer", [&] { vulkan(opt, vendor, device, false); });
    run("VulkanRaster", [&] { vulkan(opt, vendor, device, true); });
    if (vendor == 0x10de)
        run("CUDA", [&] { cuda(opt); });
    workers.clear();
    return failed ? 1 : 0;
}
