// Offscreen x64 Windows probe for the two rar8x PCI adapters.
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#define VK_NO_PROTOTYPES
#include <windows.h>
#include <d3d11.h>
#include <d3d12.h>
#include <d3dcompiler.h>
#include <dxgi1_2.h>
#include <wrl/client.h>
#include <vulkan/vulkan_core.h>
#include <bit>
#include <charconv>
#include <cstdio>
#include <cstring>
#include <format>
#include <stdexcept>
#include <vector>

using Microsoft::WRL::ComPtr;
using std::runtime_error;

static void check(long code, const char *operation) {
    if (code)
        throw runtime_error(std::format("{} returned {} (0x{:08x})", operation, code, UINT(code)));
}
#define CHECK(call) check((call), #call)

static ComPtr<IDXGIAdapter1> selectAdapter(UINT vendor, UINT device, LUID &luid) {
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
        luid = desc.AdapterLuid;
        printf("GPU %04x:%04x LUID=%08lx%08lx %ls\n", vendor, device,
               ULONG(luid.HighPart), luid.LowPart, desc.Description);
        return adapter;
    }
}

// Same triangle and two-pixel test as the buildroot m23 D3D probe.
static ComPtr<ID3DBlob> shader(const char *entry, const char *profile) {
    const char source[] = R"(
        float4 vs(uint id : SV_VertexID) : SV_Position {
            float2 p[3] = {float2(-.8,-.8),float2(0,.8),float2(.8,-.8)};
            return float4(p[id],0,1);
        }
        float4 ps() : SV_Target { return float4(1,0,0,1); }
    )";
    ComPtr<ID3DBlob> blob;
    CHECK(D3DCompile(source, sizeof(source) - 1, nullptr, nullptr, nullptr, entry, profile,
                     0, 0, &blob, nullptr));
    return blob;
}

constexpr UINT size = 64;
constexpr DXGI_FORMAT format = DXGI_FORMAT_R8G8B8A8_UNORM;
constexpr float colors[][4] = {{0, 0, 1, 1}, {0, 1, 0, 1}};

static void pixels(const void *data, UINT pitch, UINT round) {
    auto first = static_cast<const BYTE *>(data);
    auto corner = *reinterpret_cast<const UINT *>(first);
    auto center = reinterpret_cast<const UINT *>(first + pitch * (size / 2))[size / 2];
    if (corner != (round % 2 ? 0xff00ff00 : 0xffff0000) || center != 0xff0000ff)
        throw runtime_error(std::format("round {} corner={:08x} center={:08x}", round + 1, corner, center));
}

static void d3d11(IDXGIAdapter1 *adapter, UINT rounds) {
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
    auto vs = shader("vs", "vs_5_0"), ps = shader("ps", "ps_5_0");
    ComPtr<ID3D11VertexShader> vertex;
    ComPtr<ID3D11PixelShader> pixel;
    CHECK(dev->CreateVertexShader(vs->GetBufferPointer(), vs->GetBufferSize(), nullptr, &vertex));
    CHECK(dev->CreatePixelShader(ps->GetBufferPointer(), ps->GetBufferSize(), nullptr, &pixel));
    D3D11_VIEWPORT viewport{0, 0, size, size, 0, 1};
    ctx->RSSetViewports(1, &viewport);
    ctx->OMSetRenderTargets(1, view.GetAddressOf(), nullptr);
    ctx->VSSetShader(vertex.Get(), nullptr, 0);
    ctx->PSSetShader(pixel.Get(), nullptr, 0);
    ctx->IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
    for (UINT i = 0; i < rounds; ++i) {
        ctx->ClearRenderTargetView(view.Get(), colors[i % 2]);
        ctx->Draw(3, 0);
        ctx->CopyResource(staging.Get(), target.Get());
        D3D11_MAPPED_SUBRESOURCE mapped;
        CHECK(ctx->Map(staging.Get(), 0, D3D11_MAP_READ, 0, &mapped));
        pixels(mapped.pData, mapped.RowPitch, i);
        ctx->Unmap(staging.Get(), 0);
    }
}

static void d3d12(IDXGIAdapter1 *adapter, UINT rounds) {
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
    auto vs = shader("vs", "vs_5_0"), ps = shader("ps", "ps_5_0");
    D3D12_GRAPHICS_PIPELINE_STATE_DESC pd{};
    pd.pRootSignature = root.Get();
    pd.VS = {vs->GetBufferPointer(), vs->GetBufferSize()};
    pd.PS = {ps->GetBufferPointer(), ps->GetBufferSize()};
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
    for (UINT i = 0; i < rounds; ++i) {
        if (i) {
            CHECK(alloc->Reset());
            CHECK(cmd->Reset(alloc.Get(), pipeline.Get()));
        }
        cmd->ClearRenderTargetView(view, colors[i % 2], 0, nullptr);
        cmd->RSSetViewports(1, &viewport);
        cmd->RSSetScissorRects(1, &scissor);
        cmd->OMSetRenderTargets(1, &view, FALSE, nullptr);
        cmd->SetGraphicsRootSignature(root.Get());
        cmd->IASetPrimitiveTopology(D3D_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
        cmd->DrawInstanced(3, 1, 0, 0);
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
        pixels(data, dst.PlacedFootprint.Footprint.RowPitch, i);
        D3D12_RANGE written{};
        staging->Unmap(0, &written);
    }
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
static void vulkan(LUID luid, UINT rounds) {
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
        if (info.properties.deviceType != VK_PHYSICAL_DEVICE_TYPE_CPU && id.deviceLUIDValid &&
            !memcmp(id.deviceLUID, &luid, sizeof(luid))) {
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
    constexpr auto flags = VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT;
    UINT type = 0;
    while (type < props.memoryTypeCount &&
           (!(req.memoryTypeBits & (1u << type)) || (props.memoryTypes[type].propertyFlags & flags) != flags))
        ++type;
    if (type == props.memoryTypeCount)
        throw runtime_error("no coherent Vulkan readback memory");
    VkMemoryAllocateInfo ai{VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO, nullptr, req.size, type};
    VkDeviceMemory memory;
    CHECK(VK(vkAllocateMemory)(dev, &ai, nullptr, &memory));
    CHECK(VK(vkBindBufferMemory)(dev, buffer, memory, 0));
    void *data;
    CHECK(VK(vkMapMemory)(dev, memory, 0, bytes, 0, &data));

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
    for (UINT i = 0; i < rounds; ++i) {
        UINT value = 0x12340000u + i;
        CHECK(VK(vkBeginCommandBuffer)(cmd, &begin));
        VK(vkCmdFillBuffer)(cmd, buffer, 0, bytes, value);
        VK(vkCmdPipelineBarrier)(cmd, VK_PIPELINE_STAGE_TRANSFER_BIT, VK_PIPELINE_STAGE_HOST_BIT,
                                 0, 1, &barrier, 0, nullptr, 0, nullptr);
        CHECK(VK(vkEndCommandBuffer)(cmd));
        CHECK(VK(vkQueueSubmit)(queue, 1, &submit, fence));
        CHECK(VK(vkWaitForFences)(dev, 1, &fence, VK_TRUE, 10000000000ull));
        for (UINT j = 0; j < bytes / sizeof(UINT); ++j)
            if (static_cast<const UINT *>(data)[j] != value)
                throw runtime_error(std::format("round {} word {} mismatch", i + 1, j));
        CHECK(VK(vkResetFences)(dev, 1, &fence));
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
static void cuda(LUID luid, UINT rounds) {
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
    for (UINT i = 0; i < rounds; ++i) {
        UINT seed = 1234 + i;
        void *args[] = {&ptr, &seed};
        CHECK(launch(kernel, 1, 1, 1, 256, 1, 1, 0, nullptr, args, nullptr));
        CHECK(CU(cuMemcpyDtoH_v2, void *, UINT64, size_t)(result, ptr, sizeof(result)));
        for (UINT j = 0; j < 256; ++j)
            if (result[j] != seed + j)
                throw runtime_error(std::format("round {} element {} mismatch", i + 1, j));
    }
    CHECK(CU(cuMemFree_v2, UINT64)(ptr));
    CHECK(CU(cuModuleUnload, void *)(module));
    CHECK(CU(cuCtxDestroy_v2, void *)(ctx));
}
#undef CU

int main(int argc, char **argv) {
    bool nvidia = argc > 1 && !_stricmp(argv[1], "10de:28e0");
    bool amd = argc > 1 && !_stricmp(argv[1], "1002:164e");
    UINT rounds = 1;
    if (argc == 3) {
        auto end = argv[2] + strlen(argv[2]);
        auto [pos, error] = std::from_chars(argv[2], end, rounds);
        if (error != std::errc{} || pos != end)
            rounds = 0;
    }
    if ((!nvidia && !amd) || argc > 3 || !rounds) {
        fprintf(stderr, "Usage: probe.exe 10de:28e0|1002:164e [positive-rounds]\n");
        return 2;
    }
    setvbuf(stdout, nullptr, _IONBF, 0);
    LUID luid;
    ComPtr<IDXGIAdapter1> adapter;
    try {
        adapter = selectAdapter(nvidia ? 0x10de : 0x1002, nvidia ? 0x28e0 : 0x164e, luid);
    } catch (const std::exception &e) {
        fprintf(stderr, "FAIL %s %s\n", argv[1], e.what());
        return 1;
    }
    int status = 0;
    auto run = [&](const char *name, auto test, auto gpu) {
        try {
            test(gpu, rounds);
            printf("PASS %s rounds=%u\n", name, rounds);
        } catch (const std::exception &e) {
            fprintf(stderr, "FAIL %s %s\n", name, e.what());
            status = 1;
        }
    };
    run("D3D11", d3d11, adapter.Get());
    run("D3D12", d3d12, adapter.Get());
    run("Vulkan", vulkan, luid);
    if (nvidia)
        run("CUDA", cuda, luid);
    return status;
}
