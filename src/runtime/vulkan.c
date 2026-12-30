// The graphics card of a program without a browser. Vulkan has it: its library
// is looked for when the program starts, and without it the cores run all.

// ---- what is used of Vulkan 1.1, as its header has it ----------------------

typedef struct VkInstance_T *VkInstance;
typedef struct VkPhysicalDevice_T *VkPhysicalDevice;
typedef struct VkDevice_T *VkDevice;
typedef struct VkQueue_T *VkQueue;
typedef struct VkCommandBuffer_T *VkCommandBuffer;
typedef uint64_t VkHandle; // the others, on every system
typedef uint64_t VkDeviceSize;

enum { // the first number of a structure
  APPLICATION_INFO = 0,
  INSTANCE_CREATE_INFO = 1,
  DEVICE_QUEUE_CREATE_INFO = 2,
  DEVICE_CREATE_INFO = 3,
  SUBMIT_INFO = 4,
  MEMORY_ALLOCATE_INFO = 5,
  FENCE_CREATE_INFO = 8,
  BUFFER_CREATE_INFO = 12,
  SHADER_MODULE_CREATE_INFO = 16,
  PIPELINE_SHADER_STAGE_CREATE_INFO = 18,
  COMPUTE_PIPELINE_CREATE_INFO = 29,
  PIPELINE_LAYOUT_CREATE_INFO = 30,
  DESCRIPTOR_SET_LAYOUT_CREATE_INFO = 32,
  DESCRIPTOR_POOL_CREATE_INFO = 33,
  DESCRIPTOR_SET_ALLOCATE_INFO = 34,
  WRITE_DESCRIPTOR_SET = 35,
  COMMAND_POOL_CREATE_INFO = 39,
  COMMAND_BUFFER_ALLOCATE_INFO = 40,
  COMMAND_BUFFER_BEGIN_INFO = 42,
  MEMORY_BARRIER = 46,
  INTEGER_DOT_PRODUCT_FEATURES = 1000280000,
};
enum { VK_1_1 = 1 << 22 | 1 << 12 };
enum { INTEGRATED = 1, DISCRETE = 2, VIRTUAL = 3, SOFTWARE = 4 };           // what a device is
enum { GRAPHICS = 1, COMPUTE = 2 };                                        // what a queue does
enum { ON_CARD = 1, SEEN = 2, COHERENT = 4, CACHED = 8 };                  // what a memory is
enum { COPY_FROM = 1, COPY_TO = 2, UNIFORM = 0x10, STORAGE = 0x20 };       // what a buffer is for
enum { A_UNIFORM = 6, A_STORAGE = 7 };                                     // what a loop sees of it
enum { IN_COMPUTE = 0x20, BASE = 0x10, AGAIN = 2, ONCE = 1 };
enum { AT_START = 1, AT_COMPUTE = 0x800, AT_COPY = 0x1000, AT_HOST = 0x4000, AT_END = 0x2000 }; // the steps
enum { READS = 0x8000, WRITES = 0x10000 };

typedef struct {
  int32_t type; const void *next; const char *name; uint32_t version; const char *engine;
  uint32_t engine_version, api;
} VkApplicationInfo;
typedef struct {
  int32_t type; const void *next; uint32_t flags; const VkApplicationInfo *program; uint32_t layers;
  const char *const *layer_names; uint32_t extensions; const char *const *extension_names;
} VkInstanceCreateInfo;
typedef struct {
  int32_t type; const void *next; uint32_t flags, family, count; const float *priorities;
} VkDeviceQueueCreateInfo;
typedef struct { uint32_t robust, others[54]; } VkPhysicalDeviceFeatures;
typedef struct { int32_t type; const void *next; uint32_t on; } VkPhysicalDeviceShaderIntegerDotProductFeatures;
typedef struct { char name[256]; uint32_t version; } VkExtensionProperties;
typedef struct {
  int32_t type; const void *next; uint32_t flags, queues; const VkDeviceQueueCreateInfo *queue;
  uint32_t layers; const char *const *layer_names; uint32_t extensions;
  const char *const *extension_names; const VkPhysicalDeviceFeatures *features;
} VkDeviceCreateInfo;
typedef struct {
  uint32_t images[6], uniform_range, storage_range, constants, allocations, samplers;
  VkDeviceSize granularity, sparse;
  uint32_t sets, stage_samplers, stage_uniforms, stage_storages, stage_others[3], stage_all;
  uint32_t set_samplers, set_uniforms, set_moving_uniforms, set_storages, set_others[4];
  VkDeviceSize rest[47];
} VkPhysicalDeviceLimits;
typedef struct {
  uint32_t api, driver, vendor, device, kind; char name[256]; uint8_t cache[16];
  VkPhysicalDeviceLimits limits; uint32_t sparse[5];
} VkPhysicalDeviceProperties;
typedef struct {
  uint32_t types; struct { uint32_t flags, heap; } type[32]; uint32_t heaps;
  struct { VkDeviceSize size; uint32_t flags; } heap[16];
} VkPhysicalDeviceMemoryProperties;
typedef struct { uint32_t flags, count, clock, image[3]; } VkQueueFamilyProperties;
typedef struct {
  int32_t type; const void *next; uint32_t flags; VkDeviceSize size;
  uint32_t usage, sharing, families; const uint32_t *family;
} VkBufferCreateInfo;
typedef struct { VkDeviceSize size, alignment; uint32_t types; } VkMemoryRequirements;
typedef struct { int32_t type; const void *next; VkDeviceSize size; uint32_t kind; } VkMemoryAllocateInfo;
typedef struct { uint32_t binding, kind, count, stages; const void *samplers; } VkDescriptorSetLayoutBinding;
typedef struct {
  int32_t type; const void *next; uint32_t flags, count;
  const VkDescriptorSetLayoutBinding *bindings;
} VkDescriptorSetLayoutCreateInfo;
typedef struct {
  int32_t type; const void *next; uint32_t flags, count; const VkHandle *sets; uint32_t constants;
  const void *constant;
} VkPipelineLayoutCreateInfo;
typedef struct {
  int32_t type; const void *next; uint32_t flags; size_t size; const uint32_t *code;
} VkShaderModuleCreateInfo;
typedef struct {
  int32_t type; const void *next; uint32_t flags, stage; VkHandle module; const char *name;
  const void *constants;
} VkPipelineShaderStageCreateInfo;
typedef struct {
  int32_t type; const void *next; uint32_t flags; VkPipelineShaderStageCreateInfo stage;
  VkHandle layout, base; int32_t base_index;
} VkComputePipelineCreateInfo;
typedef struct { uint32_t kind, count; } VkDescriptorPoolSize;
typedef struct {
  int32_t type; const void *next; uint32_t flags, sets, count; const VkDescriptorPoolSize *sizes;
} VkDescriptorPoolCreateInfo;
typedef struct {
  int32_t type; const void *next; VkHandle pool; uint32_t count; const VkHandle *layouts;
} VkDescriptorSetAllocateInfo;
typedef struct { VkHandle buffer; VkDeviceSize from, size; } VkDescriptorBufferInfo;
typedef struct {
  int32_t type; const void *next; VkHandle set; uint32_t binding, element, count, kind;
  const void *images; const VkDescriptorBufferInfo *buffers; const void *views;
} VkWriteDescriptorSet;
typedef struct { int32_t type; const void *next; uint32_t flags, family; } VkCommandPoolCreateInfo;
typedef struct { int32_t type; const void *next; VkHandle pool; uint32_t level, count; } VkCommandBufferAllocateInfo;
typedef struct { int32_t type; const void *next; uint32_t flags; const void *outer; } VkCommandBufferBeginInfo;
typedef struct { int32_t type; const void *next; uint32_t from, to; } VkMemoryBarrier;
typedef struct { VkDeviceSize from, to, size; } VkBufferCopy;
typedef struct { int32_t type; const void *next; uint32_t flags; } VkFenceCreateInfo;
typedef struct {
  int32_t type; const void *next; uint32_t waits; const VkHandle *wait; const uint32_t *stages;
  uint32_t count; const VkCommandBuffer *commands; uint32_t signals; const VkHandle *signal;
} VkSubmitInfo;

#ifdef _WIN32
#define VK_CALL __stdcall
#else
#define VK_CALL
#endif
// The functions, with the type of what they answer: 0 when all went well.
#define VULKAN(F) \
  F(int32_t, vkEnumerateInstanceVersion, uint32_t *) \
  F(int32_t, vkCreateInstance, const VkInstanceCreateInfo *, const void *, VkInstance *) \
  F(int32_t, vkEnumeratePhysicalDevices, VkInstance, uint32_t *, VkPhysicalDevice *) \
  F(void, vkGetPhysicalDeviceProperties, VkPhysicalDevice, VkPhysicalDeviceProperties *) \
  F(void, vkGetPhysicalDeviceMemoryProperties, VkPhysicalDevice, VkPhysicalDeviceMemoryProperties *) \
  F(void, vkGetPhysicalDeviceQueueFamilyProperties, VkPhysicalDevice, uint32_t *, VkQueueFamilyProperties *) \
  F(int32_t, vkEnumerateDeviceExtensionProperties, VkPhysicalDevice, const char *, uint32_t *, \
    VkExtensionProperties *) \
  F(int32_t, vkCreateDevice, VkPhysicalDevice, const VkDeviceCreateInfo *, const void *, VkDevice *) \
  F(void, vkDestroyDevice, VkDevice, const void *) \
  F(void, vkDestroyInstance, VkInstance, const void *) \
  F(void, vkGetDeviceQueue, VkDevice, uint32_t, uint32_t, VkQueue *) \
  F(int32_t, vkCreateBuffer, VkDevice, const VkBufferCreateInfo *, const void *, VkHandle *) \
  F(void, vkDestroyBuffer, VkDevice, VkHandle, const void *) \
  F(void, vkGetBufferMemoryRequirements, VkDevice, VkHandle, VkMemoryRequirements *) \
  F(int32_t, vkAllocateMemory, VkDevice, const VkMemoryAllocateInfo *, const void *, VkHandle *) \
  F(void, vkFreeMemory, VkDevice, VkHandle, const void *) \
  F(int32_t, vkBindBufferMemory, VkDevice, VkHandle, VkHandle, VkDeviceSize) \
  F(int32_t, vkMapMemory, VkDevice, VkHandle, VkDeviceSize, VkDeviceSize, uint32_t, void **) \
  F(int32_t, vkCreateDescriptorSetLayout, VkDevice, const VkDescriptorSetLayoutCreateInfo *, const void *, VkHandle *) \
  F(int32_t, vkCreatePipelineLayout, VkDevice, const VkPipelineLayoutCreateInfo *, const void *, VkHandle *) \
  F(int32_t, vkCreateShaderModule, VkDevice, const VkShaderModuleCreateInfo *, const void *, VkHandle *) \
  F(void, vkDestroyShaderModule, VkDevice, VkHandle, const void *) \
  F(int32_t, vkCreateComputePipelines, VkDevice, VkHandle, uint32_t, const VkComputePipelineCreateInfo *, \
    const void *, VkHandle *) \
  F(int32_t, vkCreateDescriptorPool, VkDevice, const VkDescriptorPoolCreateInfo *, const void *, VkHandle *) \
  F(int32_t, vkAllocateDescriptorSets, VkDevice, const VkDescriptorSetAllocateInfo *, VkHandle *) \
  F(void, vkUpdateDescriptorSets, VkDevice, uint32_t, const VkWriteDescriptorSet *, uint32_t, const void *) \
  F(int32_t, vkCreateCommandPool, VkDevice, const VkCommandPoolCreateInfo *, const void *, VkHandle *) \
  F(int32_t, vkAllocateCommandBuffers, VkDevice, const VkCommandBufferAllocateInfo *, VkCommandBuffer *) \
  F(int32_t, vkBeginCommandBuffer, VkCommandBuffer, const VkCommandBufferBeginInfo *) \
  F(int32_t, vkEndCommandBuffer, VkCommandBuffer) \
  F(void, vkCmdBindPipeline, VkCommandBuffer, uint32_t, VkHandle) \
  F(void, vkCmdBindDescriptorSets, VkCommandBuffer, uint32_t, VkHandle, uint32_t, uint32_t, const VkHandle *, \
    uint32_t, const uint32_t *) \
  F(void, vkCmdDispatchBase, VkCommandBuffer, uint32_t, uint32_t, uint32_t, uint32_t, uint32_t, uint32_t) \
  F(void, vkCmdCopyBuffer, VkCommandBuffer, VkHandle, VkHandle, uint32_t, const VkBufferCopy *) \
  F(void, vkCmdPipelineBarrier, VkCommandBuffer, uint32_t, uint32_t, uint32_t, uint32_t, \
    const VkMemoryBarrier *, uint32_t, const void *, uint32_t, const void *) \
  F(int32_t, vkCreateFence, VkDevice, const VkFenceCreateInfo *, const void *, VkHandle *) \
  F(int32_t, vkGetFenceStatus, VkDevice, VkHandle) \
  F(int32_t, vkWaitForFences, VkDevice, uint32_t, const VkHandle *, uint32_t, uint64_t) \
  F(int32_t, vkResetFences, VkDevice, uint32_t, const VkHandle *) \
  F(int32_t, vkQueueSubmit, VkQueue, uint32_t, const VkSubmitInfo *, VkHandle)
#define DECLARE(answer, name, ...) static answer(VK_CALL *name)(__VA_ARGS__);
VULKAN(DECLARE)

// ---- the card --------------------------------------------------------------

// The code of a loop. The compiler makes a table of them.
typedef struct {
  const uint32_t *code, *plain; // the second one without `z_vk.fours`, or NULL
  int32_t size, plain_size; // of the code, in bytes
  int32_t words;  // how many numbers `u` has
  int32_t tile;   // the side of the tiles of a loop on rows and columns, or 0
  int32_t arrays; // how many it receives
} ZKernel;
enum { QUEUE = 32 }; // how many loops wait there for their turn
enum { GROUP = 64, SIDE = 8 }; // how many turns run together, and the same in rows and columns

typedef struct { VkHandle buffer, memory; char *seen; uint64_t size; int32_t cached; } ZRoom;
// What became of the code of a loop, and how many nanoseconds a group takes.
enum { SCALARS = 24 };
typedef struct {
  _Atomic int made;
  VkHandle pipeline;
  double pace;             // nanoseconds for one group, or 0
  uint32_t with[SCALARS]; // the numbers of the program when that was measured
} ZMade;
enum { WAITS, GOOD, BAD };

static struct {
  VkInstance instance;
  VkDevice device;
  VkQueue queue;
  VkPhysicalDeviceProperties about;
  VkPhysicalDeviceMemoryProperties memory;
  uint32_t arrays; // how many the code of a loop can have
  VkHandle layout, done;
  // The lists that the card has or will have, and the one that is being written.
  VkHandle set, sets[QUEUE];
  VkCommandBuffer todo, lists[QUEUE];
  int32_t queued; // how many it has not said to have done
  double takes;   // about how many nanoseconds they need
  uint64_t wide;  // what the numbers of one take, in `numbers`
  // What the loops read and answer, the arrays, a copy of those that they may
  // spoil, and what goes there and comes back.
  ZRoom numbers, flag, held[PLACES], spare[USES], go, come;
  int32_t fours; // it multiplies four numbers of 8 bits at a time
  int32_t lost; // it does not answer any more
} z_vk;

static const ZKernel *z_kernels;
static int32_t z_kernel_count;
static ZMade z_made[KERNELS];
static _Atomic int z_open;       // 0 at first, then one of these
enum { OPENING = 1, OPEN_CARD, NO_CARD };
static _Atomic int z_wanted;     // the loop that the program waits for
static _Atomic int z_leaving;    // the program ends
static _Atomic int z_taken;      // a thread has the card
static _Thread_local int z_mine; // and it is this one
static ZThread z_opener;
static int z_opens; // it was started
static int z_waits, z_software, z_apart, z_plain, z_each, z_says; // what ZEUS_CARD asks for

// ---- its memory ------------------------------------------------------------

static int wait_all(void);
static void drop(ZRoom *r) {
  if (r->buffer) wait_all();
  if (r->buffer) vkDestroyBuffer(z_vk.device, r->buffer, NULL);
  if (r->memory) vkFreeMemory(z_vk.device, r->memory, NULL);
  *r = (ZRoom){0};
}

static int allocate(ZRoom *r, const VkMemoryRequirements *of, uint32_t kind) {
  VkMemoryAllocateInfo info = {MEMORY_ALLOCATE_INFO, NULL, of->size, kind};
  uint32_t flags = z_vk.memory.type[kind].flags;
  if (vkAllocateMemory(z_vk.device, &info, NULL, &r->memory)) return r->memory = 0, 0;
  void *seen = NULL;
  if (vkBindBufferMemory(z_vk.device, r->buffer, r->memory, 0) ||
      (flags & SEEN && flags & COHERENT && vkMapMemory(z_vk.device, r->memory, 0, UINT64_MAX, 0, &seen))) {
    vkFreeMemory(z_vk.device, r->memory, NULL);
    return r->memory = 0, 0;
  }
  r->seen = seen, r->cached = (flags & CACHED) != 0;
  return 1;
}

// Makes room for `size` bytes, unless there is. The memory has all of `needs`,
// and the first that can of the rest.
static int buffer(ZRoom *r, uint64_t size, uint32_t needs, const uint32_t *nice) {
  if (size < 16) size = 16;
  if (r->size >= size && r->size / 2 <= size) return 1;
  drop(r);
  VkBufferCreateInfo info = {BUFFER_CREATE_INFO, .size = size, .usage = COPY_FROM | COPY_TO | UNIFORM | STORAGE};
  VkMemoryRequirements of;
  if (vkCreateBuffer(z_vk.device, &info, NULL, &r->buffer)) return r->buffer = 0, 0;
  vkGetBufferMemoryRequirements(z_vk.device, r->buffer, &of);
  uint32_t tried = 0;
  for (;; nice++) {
    for (uint32_t i = 0; i < z_vk.memory.types; i++) {
      uint32_t flags = z_vk.memory.type[i].flags, all = needs | *nice;
      // The other kinds are for who asks for them when it opens the card.
      if (!(of.types >> i & 1) || tried >> i & 1 || (flags & all) != all || flags > 15) continue;
      // A small window on the memory of the card, that all programs share.
      if (flags & ON_CARD && flags & SEEN && z_vk.memory.heap[z_vk.memory.type[i].heap].size <= 256 << 20) continue;
      tried |= 1u << i;
      if (allocate(r, &of, i)) return r->size = size, 1;
    }
    if (!*nice) break;
  }
  drop(r);
  return 0;
}
static int buffer_there(ZRoom *r, uint64_t size) {
  // A card in the processor has no memory of its own: the cores then read the
  // same bytes, and nothing has to come back.
  static const uint32_t far_nice[] = {ON_CARD | SEEN | COHERENT, ON_CARD, 0};
  static const uint32_t near_nice[] = {SEEN | COHERENT | CACHED, 0};
  uint32_t kind = z_vk.about.kind;
  int made = buffer(r, size, 0, kind == INTEGRATED || kind == SOFTWARE ? near_nice : far_nice);
  if (z_apart) r->seen = NULL, r->cached = 0; // to test here what other cards do
  return made;
}
static int buffer_here(ZRoom *r, uint64_t size) {
  static const uint32_t nice[] = {CACHED, 0};
  return buffer(r, size, SEEN | COHERENT, nice);
}

// ---- to start --------------------------------------------------------------

static int find_card(VkInstance instance, VkPhysicalDevice *to) {
  VkPhysicalDevice all[16];
  uint32_t count = 16;
  int best = 0;
  if (vkEnumeratePhysicalDevices(instance, &count, all) < 0) return 0;
  for (uint32_t i = 0; i < count; i++) {
    VkPhysicalDeviceProperties about;
    vkGetPhysicalDeviceProperties(all[i], &about);
    int good = about.kind == DISCRETE ? 4 : about.kind == INTEGRATED ? 3 : about.kind == VIRTUAL ? 2 : 1;
    if (about.kind == SOFTWARE) good = z_software; // the cores do as well without it
    if (about.api < VK_1_1 || good <= best) continue;
    best = good, *to = all[i], z_vk.about = about;
  }
  return best;
}

// A queue that only computes leaves the screen to the other programs.
static int find_queue(VkPhysicalDevice card, uint32_t *to) {
  VkQueueFamilyProperties all[16];
  uint32_t count = 16;
  int best = 0;
  vkGetPhysicalDeviceQueueFamilyProperties(card, &count, all);
  for (uint32_t i = 0; i < count; i++) {
    int good = !(all[i].flags & COMPUTE) || !all[i].count ? 0 : all[i].flags & GRAPHICS ? 1 : 2;
    if (good > best) best = good, *to = i;
  }
  return best;
}

static int has_extension(VkPhysicalDevice card, const char *name) {
  uint32_t count = 0;
  if (vkEnumerateDeviceExtensionProperties(card, NULL, &count, NULL) || !count) return 0;
  VkExtensionProperties *all = malloc(count * sizeof *all);
  int found = 0;
  if (all && vkEnumerateDeviceExtensionProperties(card, NULL, &count, all) >= 0)
    for (uint32_t i = 0; i < count && !found; i++) found = !strcmp(all[i].name, name);
  free(all);
  return found;
}

static int open_card(void) {
  void *library = open_vulkan();
  if (!library) return 0;
#define LOOK(answer, name, ...) \
  if (!(name = (answer(VK_CALL *)(__VA_ARGS__))find_function(library, #name))) return 0;
  VULKAN(LOOK)
  uint32_t version = 0, family = 0;
  VkPhysicalDevice card = NULL;
  VkApplicationInfo program = {APPLICATION_INFO, .engine = "zeus", .api = VK_1_1};
  VkInstanceCreateInfo start = {INSTANCE_CREATE_INFO, .program = &program};
  if (vkEnumerateInstanceVersion(&version) || version < VK_1_1) return 0;
  if (vkCreateInstance(&start, NULL, &z_vk.instance)) return 0;
  if (!find_card(z_vk.instance, &card) || !find_queue(card, &family)) return 0;
  vkGetPhysicalDeviceMemoryProperties(card, &z_vk.memory);

  // An index out of an array then reads or writes nothing else. A card that
  // cannot do it is refused here.
  VkPhysicalDeviceFeatures features = {.robust = 1};
  float first = 1;
  VkDeviceQueueCreateInfo queue = {DEVICE_QUEUE_CREATE_INFO, NULL, 0, family, 1, &first};
  VkDeviceCreateInfo device = {DEVICE_CREATE_INFO, .queues = 1, .queue = &queue, .features = &features};
  const char *products = "VK_KHR_shader_integer_dot_product";
  VkPhysicalDeviceShaderIntegerDotProductFeatures fours = {INTEGER_DOT_PRODUCT_FEATURES, NULL, 1};
  int wanted = 0;
  for (int32_t i = 0; i < z_kernel_count; i++) wanted |= z_kernels[i].plain != NULL;
  if (wanted && !z_plain && has_extension(card, products))
    device.next = &fours, device.extensions = 1, device.extension_names = &products;
  if (vkCreateDevice(card, &device, NULL, &z_vk.device)) {
    if (!device.extensions) return 0;
    device.next = NULL, device.extensions = 0;
    if (vkCreateDevice(card, &device, NULL, &z_vk.device)) return 0;
  }
  z_vk.fours = device.extensions;
  vkGetDeviceQueue(z_vk.device, family, 0, &z_vk.queue);

  // All the loops see the same: `u`, the flag, then the arrays.
  uint32_t most = z_vk.about.limits.stage_storages;
  if (most > z_vk.about.limits.set_storages) most = z_vk.about.limits.set_storages;
  for (int32_t i = 0; i < z_kernel_count; i++) {
    uint32_t count = (uint32_t)z_kernels[i].arrays;
    if (count < most && count <= USES / 2 && count > z_vk.arrays) z_vk.arrays = count;
  }
  uint32_t count = z_vk.arrays + 2;
  VkDescriptorSetLayoutBinding bindings[USES / 2 + 2];
  for (uint32_t i = 0; i < count; i++)
    bindings[i] = (VkDescriptorSetLayoutBinding){i, i ? A_STORAGE : A_UNIFORM, 1, IN_COMPUTE, NULL};
  VkHandle sets, pool, commands;
  VkDescriptorSetLayoutCreateInfo set = {DESCRIPTOR_SET_LAYOUT_CREATE_INFO, NULL, 0, count, bindings};
  if (vkCreateDescriptorSetLayout(z_vk.device, &set, NULL, &sets)) return 0;
  VkPipelineLayoutCreateInfo layout = {PIPELINE_LAYOUT_CREATE_INFO, .count = 1, .sets = &sets};
  VkDescriptorPoolSize sizes[] = {{A_UNIFORM, QUEUE}, {A_STORAGE, QUEUE * (count - 1)}};
  VkDescriptorPoolCreateInfo pools = {DESCRIPTOR_POOL_CREATE_INFO, NULL, 0, QUEUE, 2, sizes};
  if (vkCreatePipelineLayout(z_vk.device, &layout, NULL, &z_vk.layout) ||
      vkCreateDescriptorPool(z_vk.device, &pools, NULL, &pool))
    return 0;
  VkHandle same[QUEUE];
  for (int32_t i = 0; i < QUEUE; i++) same[i] = sets;
  VkDescriptorSetAllocateInfo each = {DESCRIPTOR_SET_ALLOCATE_INFO, NULL, pool, QUEUE, same};
  VkCommandPoolCreateInfo lists = {COMMAND_POOL_CREATE_INFO, NULL, AGAIN, family};
  if (vkAllocateDescriptorSets(z_vk.device, &each, z_vk.sets) ||
      vkCreateCommandPool(z_vk.device, &lists, NULL, &commands))
    return 0;
  VkCommandBufferAllocateInfo list = {COMMAND_BUFFER_ALLOCATE_INFO, NULL, commands, 0, QUEUE};
  VkFenceCreateInfo fence = {FENCE_CREATE_INFO, NULL, 0};
  int32_t words = 4;
  for (int32_t i = 0; i < z_kernel_count; i++)
    if (z_kernels[i].words > words) words = z_kernels[i].words;
  z_vk.wide = ((uint64_t)words * 4 + 255) & ~(uint64_t)255; // where any card lets one start
  return !vkAllocateCommandBuffers(z_vk.device, &list, z_vk.lists) &&
         !vkCreateFence(z_vk.device, &fence, NULL, &z_vk.done) && buffer_here(&z_vk.flag, 4) &&
         buffer_here(&z_vk.numbers, z_vk.wide * QUEUE);
}

// Gives the code of a loop to the card, which makes its own of it.
static int make(const ZKernel *k, VkHandle *to) {
  if (!k->size || (uint32_t)k->arrays > z_vk.arrays) return 0;
  if ((uint32_t)k->words * 4 > z_vk.about.limits.uniform_range) return 0;
  VkHandle module;
  VkShaderModuleCreateInfo code = {SHADER_MODULE_CREATE_INFO, NULL, 0, (size_t)k->size, k->code};
  if (k->plain && !z_vk.fours) code.size = (size_t)k->plain_size, code.code = k->plain;
  if (vkCreateShaderModule(z_vk.device, &code, NULL, &module)) return 0;
  VkComputePipelineCreateInfo info = {
      .type = COMPUTE_PIPELINE_CREATE_INFO,
      .flags = BASE,
      .stage = {PIPELINE_SHADER_STAGE_CREATE_INFO, .stage = IN_COMPUTE, .module = module, .name = "main"},
      .layout = z_vk.layout,
      .base_index = -1,
  };
  int bad = vkCreateComputePipelines(z_vk.device, 0, 1, &info, NULL, to);
  vkDestroyShaderModule(z_vk.device, module, NULL);
  return !bad;
}

// Before the program ends, or this library: the thread must not be at work then.
static void end_card(void) {
  atomic_store(&z_leaving, 1);
  if (z_opens) end_thread(z_opener);
  z_opens = 0;
#ifdef ZS_LIB
  // The process may go on, and load the library again. A loop that still runs in
  // another thread keeps the card.
  if (z_vk.device && !atomic_exchange(&z_taken, 1)) {
    for (int32_t i = 0; i < PLACES; i++) drop(&z_vk.held[i]);
    for (int32_t i = 0; i < USES; i++) drop(&z_vk.spare[i]);
    drop(&z_vk.numbers), drop(&z_vk.flag), drop(&z_vk.go), drop(&z_vk.come);
    vkDestroyDevice(z_vk.device, NULL);
    vkDestroyInstance(z_vk.instance, NULL);
    z_vk.lost = 1, z_vk.device = NULL;
  }
#endif
  if (z_says) {
    const char *name = *z_vk.about.name ? z_vk.about.name : "none";
    int refused = 0;
    for (int32_t i = 0; i < z_kernel_count; i++) refused += atomic_load(&z_made[i].made) == BAD;
    fprintf(stderr, "graphics card: %s, loops: %d, given back to the cores: %d", name, z_card.ran, z_card.given_back);
    if (refused) fprintf(stderr, ", refused: %d", refused);
    fputs("\n", stderr);
  }
  z_says = 0;
}

// What a thread does while the program starts.
static void *open_all(void *unused) {
  (void)unused;
  int good = open_card(), before = OPENING;
  // What the driver leaves for the end of the program comes after this.
  if (good) atexit(end_card);
  atomic_compare_exchange_strong(&z_open, &before, good ? OPEN_CARD : NO_CARD);
  for (int32_t i = 0; good && i < z_kernel_count && !atomic_load(&z_leaving);) {
    // The one that the program waits for, or the next one.
    int32_t k = atomic_load(&z_wanted);
    if (atomic_load(&z_made[k].made) != WAITS) k = i++;
    if (atomic_load(&z_made[k].made) != WAITS) continue;
    atomic_store(&z_made[k].made, make(&z_kernels[k], &z_made[k].pipeline) ? GOOD : BAD);
  }
  return NULL;
}

static void forget_card(void) {
  atomic_store(&z_open, NO_CARD);
  z_opens = 0, z_says = 0;
}

// The program will have loops for the card: these.
void zs_card_start(const ZKernel *all, int32_t count) {
  int before = 0;
  if (atomic_load(&z_open) || !atomic_compare_exchange_strong(&z_open, &before, OPENING)) return;
  const char *asked = getenv("ZEUS_CARD");
  if (!asked) asked = "";
  z_says = strstr(asked, "say") != NULL;
  z_software = strstr(asked, "soft") != NULL;
  z_apart = strstr(asked, "apart") != NULL;
  z_plain = strstr(asked, "plain") != NULL;
  z_each = strstr(asked, "each") != NULL; // it waits for each loop
  z_waits = z_software || strstr(asked, "wait");
  z_kernels = all, z_kernel_count = count < KERNELS ? count : KERNELS;
  z_at_end = end_card;
  if (strstr(asked, "off")) {
    atomic_store(&z_open, NO_CARD);
    return;
  }
  watch_forks();
  lock(&z_hiring);
  z_opens = start_threads(&z_opener, 1, open_all, NULL);
  if (!z_opens) atomic_store(&z_open, NO_CARD);
  unlock(&z_hiring);
}

// The first loops wait for the card a moment, then the cores begin.
static int is_late(void) {
  static _Atomic int64_t until;
  int64_t now = nanoseconds(), none = 0;
  if (!atomic_load(&until)) atomic_compare_exchange_strong(&until, &none, now + (z_waits ? INT64_MAX / 2 : 1000000000));
  if (now > atomic_load(&until)) return 1;
  nap();
  return 0;
}
static int32_t has_card(void) {
  while (atomic_load(&z_open) == OPENING)
    if (is_late()) return 0;
  return atomic_load(&z_open) == OPEN_CARD && !z_vk.lost;
}
static int32_t take_card(int32_t kernel) {
  int open = atomic_load(&z_open);
  if (!open || open == NO_CARD || kernel >= z_kernel_count || z_vk.lost) return 0;
  if (!z_mine && atomic_exchange(&z_taken, 1)) return 0;
  z_mine = 1;
  ZMade *made = &z_made[kernel];
  if (atomic_load(&made->made) == WAITS) {
    atomic_store(&z_wanted, kernel);
    while (atomic_load(&made->made) == WAITS && atomic_load(&z_open) != NO_CARD)
      if (is_late()) return 0;
  }
  return atomic_load(&made->made) == GOOD;
}
static void free_card(void) {
  if (!z_mine) return;
  z_mine = 0;
  atomic_store(&z_taken, 0);
}

// ---- a loop ----------------------------------------------------------------

// All the cores copy a large array.
enum { PIECE = 1 << 16, MANY = 1 << 22 };
static void carry_pieces(void **env, ZArena *a, int64_t first, int64_t last) {
  (void)a;
  size_t at = (size_t)first * PIECE, end = (size_t)(last + 1) * PIECE, size = *(size_t *)env[2];
  memcpy((char *)env[0] + at, (char *)env[1] + at, (end < size ? end : size) - at);
}
static void carry(void *to, const void *from, size_t size) {
  void *env[] = {to, (void *)from, &size};
  if (size < MANY) memcpy(to, from, size);
  else zs_parallel(carry_pieces, env, 0, (int64_t)((size - 1) / PIECE + 1), 0);
}

// What comes after sees all that was written before.
static void then(void) {
  VkMemoryBarrier all = {MEMORY_BARRIER, NULL, WRITES, READS | WRITES};
  uint32_t steps = AT_COMPUTE | AT_COPY;
  vkCmdPipelineBarrier(z_vk.todo, steps, steps | AT_HOST, 0, 1, &all, 0, NULL, 0, NULL);
}
static int begin(void) {
  VkCommandBufferBeginInfo info = {COMMAND_BUFFER_BEGIN_INFO, NULL, ONCE, NULL};
  z_vk.todo = z_vk.lists[z_vk.queued], z_vk.set = z_vk.sets[z_vk.queued];
  if (vkBeginCommandBuffer(z_vk.todo, &info)) return 0;
  then();
  return 1;
}
static void move(const ZRoom *from, uint64_t at, const ZRoom *to, uint64_t there, uint64_t size) {
  VkBufferCopy one = {at, there, size};
  vkCmdCopyBuffer(z_vk.todo, from->buffer, to->buffer, 1, &one);
}
// Gives lists to the card. `done` says when it has done them, and all those
// before.
static int submit(uint32_t count, VkHandle done) {
  VkSubmitInfo info = {SUBMIT_INFO, .count = 1, .commands = &z_vk.todo};
  if (vkQueueSubmit(z_vk.queue, count, &info, done)) return z_vk.lost = 1, 0;
  return 1;
}
static int wait_done(void) {
  // It takes a while to wake up: a short loop is over before.
  int64_t end = nanoseconds() + 200000;
  int state;
  while ((state = vkGetFenceStatus(z_vk.device, z_vk.done)) == 1 && nanoseconds() < end) breathe();
  if (state == 1) state = vkWaitForFences(z_vk.device, 1, &z_vk.done, 1, UINT64_MAX);
  if (state || vkResetFences(z_vk.device, 1, &z_vk.done)) return z_vk.lost = 1, 0;
  z_vk.queued = 0, z_vk.takes = 0;
  return 1;
}
static int wait_all(void) { return !z_vk.queued || z_vk.lost || (submit(0, z_vk.done) && wait_done()); }
static int end_list(void) {
  then();
  if (vkEndCommandBuffer(z_vk.todo)) return z_vk.lost = 1, 0;
  return 1;
}
// Does what is in the list, and waits for the end of it.
static int finish(void) { return end_list() && submit(1, z_vk.done) && wait_done(); }
// Does it after those that are there, and does not wait.
static int go_on(double takes) {
  if (!end_list() || !submit(1, 0)) return 0;
  z_vk.takes += takes;
  return ++z_vk.queued < QUEUE || wait_all();
}

static uint32_t over(uint32_t a, uint32_t b) { return a / b + (a % b != 0); }

enum { LONG = 40000000 }; // the most that a part of a loop takes, in nanoseconds

// The groups of a loop, in two numbers: no card takes more than 65535 in one.
static int groups_of(int32_t kernel, uint32_t size[2]) {
  const ZKernel *k = &z_kernels[kernel];
  uint32_t *u = z_card.numbers;
  if (k->tile) {
    size[0] = over(u[4], SIDE * (uint32_t)k->tile), size[1] = over(u[1], SIDE * (uint32_t)k->tile);
  } else {
    uint32_t groups = over(u[1], GROUP);
    size[0] = groups < 65535 ? groups : 65535, size[1] = over(groups, 65535);
    u[2] = size[0] * GROUP;
  }
  return size[0] <= 65535 && size[1] <= 65535;
}

// Does the time of a group say something of this loop? It has loops inside, and
// their ends are among its numbers: none may be twice what it was. Those come
// after the turns, and before the length of each array.
static int is_known(int32_t kernel) {
  const ZKernel *k = &z_kernels[kernel];
  ZMade *made = &z_made[kernel];
  const uint32_t *now = z_card.numbers + 5;
  int32_t count = k->words - 5 - k->arrays;
  if (count > SCALARS) return 0;
  int good = made->pace > 0;
  for (int32_t i = 0; i < count; i++) good &= (int32_t)now[i] <= 0 || now[i] / 2 <= made->with[i];
  if (good) return 1;
  for (int32_t i = 0; i < count; i++) made->with[i] = (int32_t)now[i] <= 0 ? 0 : now[i];
  made->pace = 0;
  return 0;
}

static void run(int32_t kernel, const uint32_t at[2], const uint32_t size[2]) {
  vkCmdBindPipeline(z_vk.todo, 1, z_made[kernel].pipeline);
  vkCmdBindDescriptorSets(z_vk.todo, 1, z_vk.layout, 0, 1, &z_vk.set, 0, NULL);
  vkCmdDispatchBase(z_vk.todo, at[0], at[1], 0, size[0], size[1], 1);
}

// The turns in groups, and the groups in parts of less than a twentieth of a
// second: the screen may need the card, and the system stops what is longer
// than a few seconds. `last` goes with the last part.
static int turns(int32_t kernel, const uint32_t size[2], void (*last)(void)) {
  ZMade *made = &z_made[kernel];
  uint32_t *flag = (uint32_t *)z_vk.flag.seen;
  *flag = 0;
  int along = size[1] > 1; // which of the two is cut
  uint32_t all = size[along], across = size[!along];
  if (!all || !across) return last(), finish(); // the arrays still go there
  for (uint32_t from = 0; from < all;) {
    double most = made->pace > 0 ? (double)LONG / made->pace / across : over(all, 64);
    uint32_t count = all - from;
    if (most < count) count = most < 1 ? 1 : (uint32_t)most;
    uint32_t at[2] = {0, 0}, part[2] = {size[0], size[1]};
    at[along] = from, part[along] = count;
    if (from && !begin()) return 0;
    run(kernel, at, part);
    from += count;
    if (from == all) last();
    int64_t start = nanoseconds();
    if (!finish()) return 0;
    double pace = (double)(nanoseconds() - start) / count / across;
    made->pace = pace > made->pace ? pace : (made->pace + pace) / 2;
    if (*(volatile uint32_t *)flag) return 0;
  }
  return 1;
}

static ZThere *use(int32_t i, ZRoom **there, uint64_t *size) {
  int32_t place = z_card.uses[i][0];
  *there = &z_vk.held[place];
  *size = (z_card.places[place].size + 3) & ~(uint64_t)3; // a copy is a number of words
  return &z_card.places[place];
}

// The arrays that come back in one go, after one another.
static void take_back(void) {
  then();
  uint64_t at = 0, size;
  ZRoom *there;
  for (int32_t i = 0; i < z_card.count; i++) {
    use(i, &there, &size);
    if (!(z_card.uses[i][1] & BRING) || !size || there->cached) continue;
    move(there, 0, &z_vk.come, at, size);
    at += size;
  }
}

static int32_t ask(int32_t kernel) {
  if (z_vk.lost || atomic_load(&z_open) != OPEN_CARD) return 0;
  uint64_t goes = 0, comes = 0, size;
  // Does the program go on without waiting for the loop? It has to be one whose
  // time is known, and which takes little of it.
  uint32_t groups[2];
  if (kernel >= 0 && !groups_of(kernel, groups)) return 0;
  double takes = kernel >= 0 && is_known(kernel) ? z_made[kernel].pace * groups[0] * groups[1] : 0;
  int leaves = kernel >= 0 && z_card.sure && !z_each && takes > 0 && takes < LONG && z_vk.takes + takes < 2 * LONG;
  ZRoom *there;
  // The arrays that no loop uses any more leave their memory when it is a lot.
  uint64_t unused = 0;
  for (int32_t i = 0; i < z_there; i++) unused += z_card.places[i].at ? 0 : z_vk.held[i].size;
  for (int32_t i = 0; i < z_there && unused > 256 << 20; i++)
    if (!z_card.places[i].at) drop(&z_vk.held[i]);
  for (int32_t i = 0; i < z_card.count; i++) {
    int32_t how = z_card.uses[i][1];
    use(i, &there, &size);
    if (size > z_vk.about.limits.storage_range) return 0;
    if (how & SEND && !buffer_there(there, size)) return 0;
    if (how & SAVE && !buffer_there(&z_vk.spare[i], size)) return 0;
    if (how & SEND && !(how & BLANK)) {
      if (!there->seen) goes += size;
      // A loop may still use what was there before.
      if (!wait_all()) return 0;
    }
    if (how & BRING && !there->cached) comes += size;
    if (how & BRING) leaves = 0;
  }
  // What is there from before would count in the time of this one.
  if (!leaves && !wait_all()) return 0;
  if ((goes && !buffer_here(&z_vk.go, goes)) || (comes && !buffer_here(&z_vk.come, comes)) || !begin()) return 0;

  // What the loop needs, and what it may spoil.
  VkDescriptorBufferInfo seen[USES / 2 + 2] = {
      {z_vk.numbers.buffer, z_vk.wide * (uint64_t)z_vk.queued, z_vk.wide}, {z_vk.flag.buffer, 0, 4}};
  VkWriteDescriptorSet sets[USES / 2 + 2];
  goes = 0;
  for (int32_t i = 0; i < z_card.count; i++) {
    int32_t how = z_card.uses[i][1];
    const ZThere *p = use(i, &there, &size);
    if (how & SEND && !(how & BLANK) && size) {
      carry(there->seen ? there->seen : z_vk.go.seen + goes, (const char *)p->at, p->size);
      if (!there->seen) move(&z_vk.go, goes, there, 0, size), goes += size;
    }
    if (how & SAVE) move(there, 0, &z_vk.spare[i], 0, size);
    if (kernel >= 0) seen[i + 2] = (VkDescriptorBufferInfo){there->buffer, 0, size ? size : 4};
  }
  int good;
  if (kernel < 0) {
    take_back();
    good = finish();
  } else {
    then();
    uint32_t count = (uint32_t)z_card.count + 2;
    for (uint32_t i = 0; i < count; i++) {
      sets[i] = (VkWriteDescriptorSet){WRITE_DESCRIPTOR_SET, .set = z_vk.set, .binding = i, .count = 1};
      sets[i].kind = i ? A_STORAGE : A_UNIFORM, sets[i].buffers = &seen[i];
    }
    vkUpdateDescriptorSets(z_vk.device, count, sets, 0, NULL);
    const uint32_t none[2] = {0, 0};
    memcpy(z_vk.numbers.seen + z_vk.wide * (uint64_t)z_vk.queued, z_card.numbers, (size_t)z_kernels[kernel].words * 4);
    good = leaves ? (run(kernel, none, groups), go_on(takes)) : turns(kernel, groups, take_back);
  }
  if (z_vk.lost) return 0;
  int undo = 0;
  comes = 0;
  for (int32_t i = 0; i < z_card.count; i++) {
    int32_t how = z_card.uses[i][1];
    const ZThere *p = use(i, &there, &size);
    if (!good && how & SAVE) {
      if (!undo++ && !begin()) return 0;
      move(&z_vk.spare[i], 0, there, 0, size);
    }
    if (!good || !(how & BRING) || !size) continue;
    carry((char *)p->at, there->cached ? there->seen : z_vk.come.seen + comes, p->size);
    if (!there->cached) comes += size;
  }
  if (undo) finish();
  return good;
}
